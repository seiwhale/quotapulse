import crypto from 'node:crypto';
import { Hono } from 'hono';
import { z } from 'zod';
import type { ServerConfig } from '../config.js';
import { runInTransaction, type ServerDatabase } from '../db/database.js';
import { assertNoForbiddenKeys, ForbiddenKeyError } from '../security/sanitize.js';
import { createBearerAuth, type AuthEnv } from './auth.js';

export type TeamRole = 'admin' | 'member';
export type SummaryViewer =
  | { role: 'admin'; userId: string }
  | { role: 'member'; userId: string }
  | { role: 'readonly' };

export function sha256Hex(value: string): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function timingSafeHexEqual(hexA: string, hexB: string): boolean {
  if (hexA.length !== hexB.length) return false;
  const bufA = Buffer.from(hexA, 'hex');
  const bufB = Buffer.from(hexB, 'hex');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

const CreateTeamSchema = z.object({
  name: z.string().trim().min(1).max(120),
  displayName: z.string().trim().min(1).max(120).optional().default('Admin'),
  monthlyBudgetUsd: z.number().min(0).optional().default(0),
  currency: z.string().trim().min(1).max(10).optional().default('USD'),
});

const JoinTeamSchema = z.object({
  inviteCode: z.string().trim().min(1).max(128),
  displayName: z.string().trim().min(1).max(120),
});

const PoolSnapshotItemSchema = z
  .object({
    id: z.string().min(1).max(128).optional(),
    providerId: z.string().min(1).max(64),
    poolLabel: z.string().max(120).nullable().optional(),
    usedUsd: z.number().min(0).nullable().optional(),
    budgetUsd: z.number().min(0).nullable().optional(),
    usedPercent: z.number().min(0).max(100).nullable().optional(),
    usedCredits: z.number().min(0).nullable().optional(),
    totalCredits: z.number().min(0).nullable().optional(),
    resetsAt: z.string().datetime({ offset: true }).nullable().optional(),
    provenance: z.enum(['official_cli', 'official_api', 'browser_ext', 'manual_clock']).optional().default('official_api'),
    capturedAt: z.string().datetime({ offset: true }),
  })
  .strict();

const PoolSnapshotBatchSchema = z.union([
  z.object({ snapshots: z.array(PoolSnapshotItemSchema).min(1) }).strict(),
  PoolSnapshotItemSchema,
]);

export interface TeamSummarySeatWindow {
  windowKey: string;
  windowType: string;
  usedPercent: number | null;
  usedCredits: number | null;
  totalCredits: number | null;
  resetsAt: string | null;
  provenance: string;
  capturedAt: string;
  isStale: boolean;
}

export interface TeamSummarySeat {
  userId?: string;
  memberDisplayName: string;
  subscriptionId: string;
  providerId: string;
  tierId: string;
  customLabel: string | null;
  monthlyPrice: number | null;
  currency: string;
  windows: TeamSummarySeatWindow[];
}

export interface TeamSummaryPoolSnapshot {
  id: string;
  providerId: string;
  poolLabel: string;
  usedUsd: number | null;
  budgetUsd: number | null;
  usedPercent: number | null;
  usedCredits: number | null;
  totalCredits: number | null;
  resetsAt: string | null;
  provenance: string;
  capturedAt: string;
}

export interface TeamSummary {
  workspace: {
    id: string;
    name: string;
    monthlyBudgetUsd: number;
    currency: string;
  };
  viewerRole: 'admin' | 'member' | 'readonly';
  aggregate: {
    memberCount: number;
    sharedSeatCount: number;
    seatMonthlySpendUsd: number;
    poolUsedUsd: number;
    totalSpendUsd: number;
    monthlyBudgetUsd: number;
    budgetUsedPercent: number | null;
    averageUsedPercent: number | null;
    highUsageSeatCount: number;
    byProvider: Array<{
      providerId: string;
      seatCount: number;
      monthlySpendUsd: number;
      avgUsedPercent: number | null;
      maxUsedPercent: number | null;
    }>;
  };
  poolSnapshots: TeamSummaryPoolSnapshot[];
  seats: TeamSummarySeat[];
}

interface WorkspaceRow {
  id: string;
  name: string;
  monthly_budget_usd: number;
  currency: string;
}

interface SharedSubRow {
  user_id: string;
  display_name: string;
  subscription_id: string;
  provider_id: string;
  tier_id: string;
  custom_label: string | null;
  monthly_price: number | null;
  currency: string;
}

interface PoolRow {
  id: string;
  provider_id: string;
  pool_label: string;
  used_usd: number | null;
  budget_usd: number | null;
  used_percent: number | null;
  used_credits: number | null;
  total_credits: number | null;
  resets_at: string | null;
  provenance: string;
  captured_at: string;
}

export function buildTeamSummary(db: ServerDatabase, workspaceId: string, viewer: SummaryViewer): TeamSummary | null {
  const ws = db
    .prepare('SELECT id, name, monthly_budget_usd, currency FROM team_workspaces WHERE id = ?')
    .get(workspaceId) as WorkspaceRow | undefined;
  if (!ws) return null;

  const memberCount = (
    db.prepare('SELECT COUNT(*) as c FROM team_members WHERE workspace_id = ?').get(workspaceId) as { c: number }
  ).c;

  const sharedSubs = db
    .prepare(`
      SELECT s.user_id, tm.display_name, s.id AS subscription_id, s.provider_id, s.tier_id,
             s.custom_label, s.monthly_price, s.currency
      FROM subscriptions s
      INNER JOIN team_members tm ON tm.workspace_id = s.share_to_team_id AND tm.user_id = s.user_id
      WHERE s.share_to_team_id = ? AND s.deleted = 0
      ORDER BY s.provider_id ASC, tm.display_name ASC, s.id ASC
    `)
    .all(workspaceId) as unknown as SharedSubRow[];

  const winStmt = db.prepare(`
    SELECT window_key, window_type, used_percent, used_credits, total_credits,
           resets_at, provenance, captured_at, is_stale
    FROM quota_windows
    WHERE user_id = ? AND subscription_id = ?
    ORDER BY window_key ASC
  `);

  const allSeats: Array<TeamSummarySeat & { _userId: string }> = sharedSubs.map((row) => {
    const winRows = winStmt.all(row.user_id, row.subscription_id) as Array<{
      window_key: string;
      window_type: string;
      used_percent: number | null;
      used_credits: number | null;
      total_credits: number | null;
      resets_at: string | null;
      provenance: string;
      captured_at: string;
      is_stale: number;
    }>;
    return {
      _userId: row.user_id,
      userId: row.user_id,
      memberDisplayName: row.display_name,
      subscriptionId: row.subscription_id,
      providerId: row.provider_id,
      tierId: row.tier_id,
      customLabel: row.custom_label,
      monthlyPrice: row.monthly_price,
      currency: row.currency,
      windows: winRows.map((w) => ({
        windowKey: w.window_key,
        windowType: w.window_type,
        usedPercent: w.used_percent,
        usedCredits: w.used_credits,
        totalCredits: w.total_credits,
        resetsAt: w.resets_at,
        provenance: w.provenance,
        capturedAt: w.captured_at,
        isStale: w.is_stale === 1,
      })),
    };
  });

  // Latest pool snapshot per (provider_id, pool_label)
  const poolRows = db
    .prepare(`
      SELECT id, provider_id, pool_label, used_usd, budget_usd, used_percent,
             used_credits, total_credits, resets_at, provenance, captured_at
      FROM team_pool_snapshots
      WHERE workspace_id = ?
      ORDER BY captured_at DESC, server_updated_at DESC
    `)
    .all(workspaceId) as unknown as PoolRow[];

  const latestPoolsMap = new Map<string, TeamSummaryPoolSnapshot>();
  for (const row of poolRows) {
    const key = `${row.provider_id}::${row.pool_label}`;
    if (!latestPoolsMap.has(key)) {
      latestPoolsMap.set(key, {
        id: row.id,
        providerId: row.provider_id,
        poolLabel: row.pool_label,
        usedUsd: row.used_usd,
        budgetUsd: row.budget_usd,
        usedPercent: row.used_percent,
        usedCredits: row.used_credits,
        totalCredits: row.total_credits,
        resetsAt: row.resets_at,
        provenance: row.provenance,
        capturedAt: row.captured_at,
      });
    }
  }
  const poolSnapshots = Array.from(latestPoolsMap.values());

  return assembleTeamSummary(ws, memberCount, allSeats, poolSnapshots, viewer);
}

function assembleTeamSummary(
  ws: WorkspaceRow,
  memberCount: number,
  allSeats: Array<TeamSummarySeat & { _userId: string }>,
  poolSnapshots: TeamSummaryPoolSnapshot[],
  viewer: SummaryViewer,
): TeamSummary {
  let seatMonthlySpendUsd = 0;
  let highUsageSeatCount = 0;
  const seatMaxUsages: number[] = [];
  const providerAgg = new Map<string, { seatCount: number; spend: number; usages: number[] }>();

  for (const seat of allSeats) {
    const price = seat.monthlyPrice ?? 0;
    seatMonthlySpendUsd += price;
    const validUsages = seat.windows
      .filter((w) => !w.isStale && w.usedPercent !== null)
      .map((w) => w.usedPercent as number);
    const maxSeatUsage = validUsages.length > 0 ? Math.max(...validUsages) : null;
    if (maxSeatUsage !== null) {
      seatMaxUsages.push(maxSeatUsage);
      if (maxSeatUsage >= 80) highUsageSeatCount += 1;
    }

    const entry = providerAgg.get(seat.providerId) ?? { seatCount: 0, spend: 0, usages: [] };
    entry.seatCount += 1;
    entry.spend += price;
    if (maxSeatUsage !== null) entry.usages.push(maxSeatUsage);
    providerAgg.set(seat.providerId, entry);
  }

  const poolUsedUsd = poolSnapshots.reduce((sum, p) => sum + (p.usedUsd ?? 0), 0);
  const totalSpendUsd = Number((seatMonthlySpendUsd + poolUsedUsd).toFixed(2));
  const budgetUsedPercent =
    ws.monthly_budget_usd > 0
      ? Number(((totalSpendUsd / ws.monthly_budget_usd) * 100).toFixed(2))
      : null;
  const averageUsedPercent =
    seatMaxUsages.length > 0
      ? Number((seatMaxUsages.reduce((a, b) => a + b, 0) / seatMaxUsages.length).toFixed(2))
      : null;

  const byProvider = Array.from(providerAgg.entries()).map(([providerId, stat]) => ({
    providerId,
    seatCount: stat.seatCount,
    monthlySpendUsd: Number(stat.spend.toFixed(2)),
    avgUsedPercent:
      stat.usages.length > 0
        ? Number((stat.usages.reduce((a, b) => a + b, 0) / stat.usages.length).toFixed(2))
        : null,
    maxUsedPercent: stat.usages.length > 0 ? Math.max(...stat.usages) : null,
  }));

  const visibleSeats: TeamSummarySeat[] = allSeats
    .filter((seat) => (viewer.role === 'member' ? seat._userId === viewer.userId : true))
    .map(({ _userId: _ignored, userId, ...rest }) =>
      viewer.role === 'readonly' ? rest : { userId, ...rest },
    );

  return {
    workspace: {
      id: ws.id,
      name: ws.name,
      monthlyBudgetUsd: ws.monthly_budget_usd,
      currency: ws.currency,
    },
    viewerRole: viewer.role,
    aggregate: {
      memberCount,
      sharedSeatCount: allSeats.length,
      seatMonthlySpendUsd: Number(seatMonthlySpendUsd.toFixed(2)),
      poolUsedUsd: Number(poolUsedUsd.toFixed(2)),
      totalSpendUsd,
      monthlyBudgetUsd: ws.monthly_budget_usd,
      budgetUsedPercent,
      averageUsedPercent,
      highUsageSeatCount,
      byProvider,
    },
    poolSnapshots,
    seats: visibleSeats,
  };
}

async function readJsonBody(req: { text(): Promise<string> }): Promise<{ ok: true; data: unknown } | { ok: false }> {
  const text = await req.text();
  if (!text.trim()) return { ok: true, data: {} };
  try {
    return { ok: true, data: JSON.parse(text) };
  } catch {
    return { ok: false };
  }
}

export function createTeamRoutes(db: ServerDatabase, config: ServerConfig): Hono<AuthEnv> {
  const router = new Hono<AuthEnv>();
  const requireAuth = createBearerAuth(db, config);

  const insertWorkspaceStmt = db.prepare(`
    INSERT INTO team_workspaces (
      id, name, invite_code_hash, readonly_token_hash, monthly_budget_usd,
      currency, created_by_user_id, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const insertMemberStmt = db.prepare(`
    INSERT INTO team_members (workspace_id, user_id, display_name, role, joined_at)
    VALUES (?, ?, ?, ?, ?)
  `);
  const findMemberStmt = db.prepare(
    'SELECT workspace_id, user_id, display_name, role, joined_at FROM team_members WHERE workspace_id = ? AND user_id = ?',
  );
  const updateMemberNameStmt = db.prepare(
    'UPDATE team_members SET display_name = ? WHERE workspace_id = ? AND user_id = ?',
  );
  const findWorkspaceByInviteStmt = db.prepare(
    'SELECT id, name, invite_code_hash FROM team_workspaces WHERE invite_code_hash = ?',
  );
  const listMyTeamsStmt = db.prepare(`
    SELECT w.id, w.name, w.monthly_budget_usd, w.currency, m.role, m.display_name, m.joined_at
    FROM team_members m
    INNER JOIN team_workspaces w ON w.id = m.workspace_id
    WHERE m.user_id = ?
    ORDER BY m.joined_at ASC
  `);
  const insertPoolSnapshotStmt = db.prepare(`
    INSERT INTO team_pool_snapshots (
      id, workspace_id, provider_id, pool_label, used_usd, budget_usd,
      used_percent, used_credits, total_credits, resets_at, provenance,
      captured_at, submitted_by_user_id, server_updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(workspace_id, id) DO UPDATE SET
      provider_id = excluded.provider_id,
      pool_label = excluded.pool_label,
      used_usd = excluded.used_usd,
      budget_usd = excluded.budget_usd,
      used_percent = excluded.used_percent,
      used_credits = excluded.used_credits,
      total_credits = excluded.total_credits,
      resets_at = excluded.resets_at,
      provenance = excluded.provenance,
      captured_at = excluded.captured_at,
      submitted_by_user_id = excluded.submitted_by_user_id,
      server_updated_at = excluded.server_updated_at
  `);
  const updateReadonlyTokenStmt = db.prepare(
    'UPDATE team_workspaces SET readonly_token_hash = ?, updated_at = ? WHERE id = ?',
  );

  router.get('/v1/teams', requireAuth, (c) => {
    const { userId } = c.get('auth');
    const rows = listMyTeamsStmt.all(userId) as Array<{
      id: string;
      name: string;
      monthly_budget_usd: number;
      currency: string;
      role: TeamRole;
      display_name: string;
      joined_at: string;
    }>;
    return c.json({
      teams: rows.map((r) => ({
        workspaceId: r.id,
        name: r.name,
        monthlyBudgetUsd: r.monthly_budget_usd,
        currency: r.currency,
        role: r.role,
        displayName: r.display_name,
        joinedAt: r.joined_at,
      })),
    });
  });

  router.post('/v1/teams', requireAuth, async (c) => {
    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);
    const parsed = CreateTeamSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { userId } = c.get('auth');
    const nowIso = new Date(config.now()).toISOString();
    const workspaceId = crypto.randomUUID();
    const inviteCode = `qp_inv_${crypto.randomBytes(12).toString('base64url')}`;
    const readonlyToken = `qp_ro_${crypto.randomBytes(24).toString('base64url')}`;

    runInTransaction(db, () => {
      insertWorkspaceStmt.run(
        workspaceId,
        parsed.data.name,
        sha256Hex(inviteCode),
        sha256Hex(readonlyToken),
        parsed.data.monthlyBudgetUsd,
        parsed.data.currency,
        userId,
        nowIso,
        nowIso,
      );
      insertMemberStmt.run(workspaceId, userId, parsed.data.displayName, 'admin', nowIso);
    });

    return c.json(
      {
        workspaceId,
        name: parsed.data.name,
        monthlyBudgetUsd: parsed.data.monthlyBudgetUsd,
        currency: parsed.data.currency,
        inviteCode,
        readonlyToken,
        role: 'admin',
        createdAt: nowIso,
      },
      201,
    );
  });

  return mountTeamMemberRoutes(router, db, config, {
    requireAuth,
    findMemberStmt,
    updateMemberNameStmt,
    insertMemberStmt,
    findWorkspaceByInviteStmt,
    insertPoolSnapshotStmt,
    updateReadonlyTokenStmt,
  });
}

function mountTeamMemberRoutes(
  router: Hono<AuthEnv>,
  db: ServerDatabase,
  config: ServerConfig,
  deps: {
    requireAuth: ReturnType<typeof createBearerAuth>;
    findMemberStmt: ReturnType<ServerDatabase['prepare']>;
    updateMemberNameStmt: ReturnType<ServerDatabase['prepare']>;
    insertMemberStmt: ReturnType<ServerDatabase['prepare']>;
    findWorkspaceByInviteStmt: ReturnType<ServerDatabase['prepare']>;
    insertPoolSnapshotStmt: ReturnType<ServerDatabase['prepare']>;
    updateReadonlyTokenStmt: ReturnType<ServerDatabase['prepare']>;
  },
): Hono<AuthEnv> {
  router.post('/v1/teams/join', deps.requireAuth, async (c) => {
    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);
    const parsed = JoinTeamSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const codeHash = sha256Hex(parsed.data.inviteCode);
    const ws = deps.findWorkspaceByInviteStmt.get(codeHash) as
      | { id: string; name: string; invite_code_hash: string }
      | undefined;
    if (!ws || !timingSafeHexEqual(ws.invite_code_hash, codeHash)) {
      return c.json({ error: 'Invalid invite code' }, 404);
    }

    const { userId } = c.get('auth');
    const nowIso = new Date(config.now()).toISOString();
    const existing = deps.findMemberStmt.get(ws.id, userId) as
      | { role: TeamRole; joined_at: string }
      | undefined;

    if (existing) {
      deps.updateMemberNameStmt.run(parsed.data.displayName, ws.id, userId);
      return c.json({
        workspaceId: ws.id,
        name: ws.name,
        role: existing.role,
        displayName: parsed.data.displayName,
        joinedAt: existing.joined_at,
      });
    }

    deps.insertMemberStmt.run(ws.id, userId, parsed.data.displayName, 'member', nowIso);
    return c.json(
      {
        workspaceId: ws.id,
        name: ws.name,
        role: 'member',
        displayName: parsed.data.displayName,
        joinedAt: nowIso,
      },
      201,
    );
  });

  router.post('/v1/teams/:id/pool-snapshots', deps.requireAuth, async (c) => {
    const workspaceId = c.req.param('id');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member || member.role !== 'admin') {
      return c.json({ error: 'Admin role required to submit pool snapshots' }, 403);
    }

    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);

    // Review Focus #2: sanitize raw parsed JSON BEFORE Zod validation
    try {
      assertNoForbiddenKeys(raw.data);
    } catch (err) {
      if (err instanceof ForbiddenKeyError) {
        return c.json({ error: err.message, code: err.code, key: err.key, path: err.keyPath }, 400);
      }
      throw err;
    }

    const parsed = PoolSnapshotBatchSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const items = 'snapshots' in parsed.data ? parsed.data.snapshots : [parsed.data];
    const serverTime = new Date(config.now()).toISOString();
    const stored: TeamSummaryPoolSnapshot[] = [];

    runInTransaction(db, () => {
      for (const item of items) {
        const id = item.id ?? crypto.randomUUID();
        const poolLabel = item.poolLabel ?? '';
        let usedPercent = item.usedPercent ?? null;
        if (usedPercent === null && item.usedUsd != null && item.budgetUsd != null && item.budgetUsd > 0) {
          usedPercent = Math.min(100, Number(((item.usedUsd / item.budgetUsd) * 100).toFixed(2)));
        } else if (usedPercent === null && item.usedCredits != null && item.totalCredits != null && item.totalCredits > 0) {
          usedPercent = Math.min(100, Number(((item.usedCredits / item.totalCredits) * 100).toFixed(2)));
        }
        const capturedAt = new Date(item.capturedAt).toISOString();
        const resetsAt = item.resetsAt ? new Date(item.resetsAt).toISOString() : null;

        deps.insertPoolSnapshotStmt.run(
          id,
          workspaceId,
          item.providerId,
          poolLabel,
          item.usedUsd ?? null,
          item.budgetUsd ?? null,
          usedPercent,
          item.usedCredits ?? null,
          item.totalCredits ?? null,
          resetsAt,
          item.provenance,
          capturedAt,
          userId,
          serverTime,
        );

        stored.push({
          id,
          providerId: item.providerId,
          poolLabel,
          usedUsd: item.usedUsd ?? null,
          budgetUsd: item.budgetUsd ?? null,
          usedPercent,
          usedCredits: item.usedCredits ?? null,
          totalCredits: item.totalCredits ?? null,
          resetsAt,
          provenance: item.provenance,
          capturedAt,
        });
      }
    });

    return c.json({ accepted: stored.length, snapshots: stored, serverTime }, 201);
  });

  router.get('/v1/teams/:id/summary', deps.requireAuth, (c) => {
    const workspaceId = c.req.param('id');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member) {
      return c.json({ error: 'Workspace membership required' }, 403);
    }

    const summary = buildTeamSummary(db, workspaceId, { role: member.role, userId });
    if (!summary) {
      return c.json({ error: 'Workspace not found' }, 404);
    }
    return c.json(summary);
  });

  router.post('/v1/teams/:id/rotate-token', deps.requireAuth, (c) => {
    const workspaceId = c.req.param('id');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member || member.role !== 'admin') {
      return c.json({ error: 'Admin role required to rotate readonly token' }, 403);
    }

    const rotatedAt = new Date(config.now()).toISOString();
    const readonlyToken = `qp_ro_${crypto.randomBytes(24).toString('base64url')}`;
    const res = deps.updateReadonlyTokenStmt.run(sha256Hex(readonlyToken), rotatedAt, workspaceId);
    if (res.changes !== 1) {
      return c.json({ error: 'Workspace not found' }, 404);
    }

    return c.json({ workspaceId, readonlyToken, rotatedAt });
  });

  return router;
}
