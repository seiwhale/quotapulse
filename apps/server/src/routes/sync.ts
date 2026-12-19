import crypto from 'node:crypto';
import { Hono } from 'hono';
import { z } from 'zod';
import type { ServerConfig } from '../config.js';
import { runInTransaction, type ServerDatabase } from '../db/database.js';
import { assertNoForbiddenKeys, ForbiddenKeyError } from '../security/sanitize.js';
import { createBearerAuth, type AuthEnv } from './auth.js';

export const PROVENANCE_PRIORITY = {
  official_cli: 4,
  official_api: 3,
  browser_ext: 2,
  manual_clock: 1,
} as const;

export type Provenance = keyof typeof PROVENANCE_PRIORITY;

export const STALE_OVERRIDE_MS = 2 * 60 * 60 * 1000; // 7,200,000 ms (2 hours)

const ProvenanceSchema = z.enum(['official_cli', 'official_api', 'browser_ext', 'manual_clock']);

const WeeklyResetAnchorSchema = z
  .object({
    dayOfWeek: z.number().int().min(0).max(6),
    hour: z.number().int().min(0).max(23),
    minute: z.number().int().min(0).max(59),
    timezone: z.string().min(1),
  })
  .strict();

const QuietHoursSchema = z
  .object({
    startHour: z.number().int().min(0).max(23),
    endHour: z.number().int().min(0).max(23),
    timezone: z.string().min(1).max(64).optional(),
  })
  .strict();

const AlertConfigSchema = z
  .object({
    resetSoonMinutes: z.number().int().min(0).max(1440).optional(),
    antiWasteMinutes: z.number().int().min(0).max(10080).optional(),
    antiWasteMinRemainingPercent: z.number().min(0).max(100).optional(),
    thresholdWarningPercent: z.number().min(0).max(100).optional(),
    thresholdCriticalPercent: z.number().min(0).max(100).optional(),
    muted: z.boolean().optional(),
    enableResetRecovery: z.boolean().optional(),
    enableAntiWaste: z.boolean().optional(),
    quietHours: QuietHoursSchema.nullable().optional(),
  })
  .strict();

const SubscriptionSchema = z.object({
  id: z.string().min(1).max(128),
  providerId: z.string().min(1).max(64),
  tierId: z.string().min(1).max(64),
  customLabel: z.string().max(120).nullable().optional(),
  monthlyPrice: z.number().min(0).nullable().optional(),
  currency: z.string().min(1).max(10).optional().default('USD'),
  billingDay: z.number().int().min(1).max(31).nullable().optional(),
  weeklyResetAnchor: WeeklyResetAnchorSchema.nullable().optional(),
  sourceMode: z.enum(['manual_clock', 'auto_desktop', 'official_api', 'browser_ext']).optional().default('manual_clock'),
  shareToTeamId: z.string().max(128).nullable().optional(),
  alertConfig: AlertConfigSchema.nullable().optional(),
  deleted: z.boolean().optional().default(false),
  updatedAt: z.string().datetime({ offset: true }),
});

const WindowSchema = z.object({
  subscriptionId: z.string().min(1).max(128),
  windowKey: z.string().min(1).max(64),
  windowType: z.string().min(1).max(64).optional().default('rolling_from_first_use'),
  usedPercent: z.number().min(0).max(100).nullable().optional(),
  usedCredits: z.number().min(0).nullable().optional(),
  totalCredits: z.number().min(0).nullable().optional(),
  resetsAt: z.string().datetime({ offset: true }).nullable().optional(),
  startedAt: z.string().datetime({ offset: true }).nullable().optional(),
  provenance: ProvenanceSchema,
  capturedAt: z.string().datetime({ offset: true }),
  isStale: z.boolean().optional().default(false),
  rolloverMonths: z.number().int().min(0).optional().default(0),
});

const HistorySchema = z.object({
  id: z.string().min(1).max(128).optional(),
  subscriptionId: z.string().min(1).max(128),
  windowKey: z.string().min(1).max(64),
  usedPercent: z.number().min(0).max(100).nullable().optional(),
  usedCredits: z.number().min(0).nullable().optional(),
  provenance: ProvenanceSchema.optional().default('manual_clock'),
  capturedAt: z.string().datetime({ offset: true }),
});

const SyncPushSchema = z.object({
  subscriptions: z.array(SubscriptionSchema).optional().default([]),
  windows: z.array(WindowSchema).optional().default([]),
  history: z.array(HistorySchema).optional().default([]),
});

export function shouldAcceptWindow(
  existing: { provenance: Provenance; capturedAt: string } | undefined,
  incoming: { provenance: Provenance; capturedAt: string },
): { accept: true } | { accept: false; reason: string } {
  if (!existing) {
    return { accept: true };
  }

  const existingPrio = PROVENANCE_PRIORITY[existing.provenance];
  const incomingPrio = PROVENANCE_PRIORITY[incoming.provenance];
  const existingMs = Date.parse(existing.capturedAt);
  const incomingMs = Date.parse(incoming.capturedAt);

  if (incomingPrio < existingPrio) {
    if (incomingMs - existingMs > STALE_OVERRIDE_MS) {
      return { accept: true };
    }
    return { accept: false, reason: 'lower_provenance_cannot_overwrite_fresh_snapshot' };
  }

  if (incomingPrio === existingPrio) {
    if (incomingMs >= existingMs) {
      return { accept: true };
    }
    return { accept: false, reason: 'older_snapshot' };
  }

  if (existingMs - incomingMs <= STALE_OVERRIDE_MS) {
    return { accept: true };
  }
  return { accept: false, reason: 'higher_provenance_snapshot_too_stale' };
}

interface SubscriptionRow {
  id: string;
  provider_id: string;
  tier_id: string;
  custom_label: string | null;
  monthly_price: number | null;
  currency: string;
  billing_day: number | null;
  weekly_reset_anchor_json: string | null;
  source_mode: string;
  share_to_team_id: string | null;
  alert_config_json: string | null;
  deleted: number;
  updated_at: string;
}

interface WindowRow {
  subscription_id: string;
  window_key: string;
  window_type: string;
  used_percent: number | null;
  used_credits: number | null;
  total_credits: number | null;
  resets_at: string | null;
  started_at: string | null;
  provenance: Provenance;
  captured_at: string;
  is_stale: number;
  rollover_months: number;
}

function mapSubscriptionRow(row: SubscriptionRow) {
  return {
    id: row.id,
    providerId: row.provider_id,
    tierId: row.tier_id,
    customLabel: row.custom_label,
    monthlyPrice: row.monthly_price,
    currency: row.currency,
    billingDay: row.billing_day,
    weeklyResetAnchor: row.weekly_reset_anchor_json ? JSON.parse(row.weekly_reset_anchor_json) : null,
    sourceMode: row.source_mode,
    shareToTeamId: row.share_to_team_id,
    alertConfig: row.alert_config_json ? JSON.parse(row.alert_config_json) : null,
    deleted: row.deleted === 1,
    updatedAt: row.updated_at,
  };
}

function mapWindowRow(row: WindowRow) {
  return {
    subscriptionId: row.subscription_id,
    windowKey: row.window_key,
    windowType: row.window_type,
    usedPercent: row.used_percent,
    usedCredits: row.used_credits,
    totalCredits: row.total_credits,
    resetsAt: row.resets_at,
    startedAt: row.started_at,
    provenance: row.provenance,
    capturedAt: row.captured_at,
    isStale: row.is_stale === 1,
    rolloverMonths: row.rollover_months,
  };
}

export function createSyncRoutes(db: ServerDatabase, config: ServerConfig): Hono<AuthEnv> {
  const router = new Hono<AuthEnv>();
  const requireAuth = createBearerAuth(db, config);

  const findSubStmt = db.prepare('SELECT updated_at FROM subscriptions WHERE user_id = ? AND id = ?');
  const upsertSubStmt = db.prepare(`
    INSERT INTO subscriptions (
      user_id, id, provider_id, tier_id, custom_label, monthly_price, currency,
      billing_day, weekly_reset_anchor_json, source_mode, share_to_team_id,
      alert_config_json, deleted, updated_at, server_updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(user_id, id) DO UPDATE SET
      provider_id = excluded.provider_id,
      tier_id = excluded.tier_id,
      custom_label = excluded.custom_label,
      monthly_price = excluded.monthly_price,
      currency = excluded.currency,
      billing_day = excluded.billing_day,
      weekly_reset_anchor_json = excluded.weekly_reset_anchor_json,
      source_mode = excluded.source_mode,
      share_to_team_id = excluded.share_to_team_id,
      alert_config_json = excluded.alert_config_json,
      deleted = excluded.deleted,
      updated_at = excluded.updated_at,
      server_updated_at = excluded.server_updated_at
  `);

  const findWinStmt = db.prepare(
    'SELECT provenance, captured_at FROM quota_windows WHERE user_id = ? AND subscription_id = ? AND window_key = ?',
  );
  const upsertWinStmt = db.prepare(`
    INSERT INTO quota_windows (
      user_id, subscription_id, window_key, window_type, used_percent, used_credits,
      total_credits, resets_at, started_at, provenance, captured_at, is_stale,
      rollover_months, server_updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(user_id, subscription_id, window_key) DO UPDATE SET
      window_type = excluded.window_type,
      used_percent = excluded.used_percent,
      used_credits = excluded.used_credits,
      total_credits = excluded.total_credits,
      resets_at = excluded.resets_at,
      started_at = excluded.started_at,
      provenance = excluded.provenance,
      captured_at = excluded.captured_at,
      is_stale = excluded.is_stale,
      rollover_months = excluded.rollover_months,
      server_updated_at = excluded.server_updated_at
  `);

  const insertHistoryStmt = db.prepare(`
    INSERT OR IGNORE INTO usage_history (
      id, user_id, subscription_id, window_key, used_percent, used_credits,
      provenance, captured_at, server_updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);

  const pullSubsAllStmt = db.prepare(
    'SELECT * FROM subscriptions WHERE user_id = ? ORDER BY server_updated_at ASC, id ASC',
  );
  const pullSubsSinceStmt = db.prepare(
    'SELECT * FROM subscriptions WHERE user_id = ? AND server_updated_at > ? ORDER BY server_updated_at ASC, id ASC',
  );
  const pullWinsAllStmt = db.prepare(
    'SELECT * FROM quota_windows WHERE user_id = ? ORDER BY server_updated_at ASC, subscription_id ASC, window_key ASC',
  );
  const pullWinsSinceStmt = db.prepare(
    'SELECT * FROM quota_windows WHERE user_id = ? AND server_updated_at > ? ORDER BY server_updated_at ASC, subscription_id ASC, window_key ASC',
  );

  router.post('/v1/sync/push', requireAuth, async (c) => {
    let rawBody: unknown;
    try {
      const text = await c.req.text();
      rawBody = text.trim() ? JSON.parse(text) : {};
    } catch {
      return c.json({ error: 'Invalid JSON body' }, 400);
    }

    try {
      assertNoForbiddenKeys(rawBody);
    } catch (err) {
      if (err instanceof ForbiddenKeyError) {
        return c.json({ error: err.message, code: err.code, key: err.key, path: err.keyPath }, 400);
      }
      throw err;
    }

    const parsed = SyncPushSchema.safeParse(rawBody);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { userId } = c.get('auth');
    const serverTime = new Date(config.now()).toISOString();
    const rejections: Array<{ type: 'subscription' | 'window' | 'history'; key: string; reason: string }> = [];
    const counts = {
      subscriptions: { accepted: 0, rejected: 0 },
      windows: { accepted: 0, rejected: 0 },
      history: { accepted: 0, rejected: 0 },
    };

    runInTransaction(db, () => {
      for (const sub of parsed.data.subscriptions) {
        const existing = findSubStmt.get(userId, sub.id) as { updated_at: string } | undefined;
        if (existing && Date.parse(sub.updatedAt) < Date.parse(existing.updated_at)) {
          counts.subscriptions.rejected += 1;
          rejections.push({ type: 'subscription', key: sub.id, reason: 'older_subscription' });
          continue;
        }
        upsertSubStmt.run(
          userId,
          sub.id,
          sub.providerId,
          sub.tierId,
          sub.customLabel ?? null,
          sub.monthlyPrice ?? null,
          sub.currency,
          sub.billingDay ?? null,
          sub.weeklyResetAnchor ? JSON.stringify(sub.weeklyResetAnchor) : null,
          sub.sourceMode,
          sub.shareToTeamId ?? null,
          sub.alertConfig ? JSON.stringify(sub.alertConfig) : null,
          sub.deleted ? 1 : 0,
          new Date(sub.updatedAt).toISOString(),
          serverTime,
        );
        counts.subscriptions.accepted += 1;
      }

      for (const win of parsed.data.windows) {
        const existing = findWinStmt.get(userId, win.subscriptionId, win.windowKey) as
          | { provenance: Provenance; captured_at: string }
          | undefined;
        const decision = shouldAcceptWindow(
          existing ? { provenance: existing.provenance, capturedAt: existing.captured_at } : undefined,
          { provenance: win.provenance, capturedAt: win.capturedAt },
        );
        if (!decision.accept) {
          counts.windows.rejected += 1;
          rejections.push({ type: 'window', key: `${win.subscriptionId}:${win.windowKey}`, reason: decision.reason });
          continue;
        }
        upsertWinStmt.run(
          userId,
          win.subscriptionId,
          win.windowKey,
          win.windowType,
          win.usedPercent ?? null,
          win.usedCredits ?? null,
          win.totalCredits ?? null,
          win.resetsAt ? new Date(win.resetsAt).toISOString() : null,
          win.startedAt ? new Date(win.startedAt).toISOString() : null,
          win.provenance,
          new Date(win.capturedAt).toISOString(),
          win.isStale ? 1 : 0,
          win.rolloverMonths,
          serverTime,
        );
        counts.windows.accepted += 1;
      }

      for (const item of parsed.data.history) {
        const res = insertHistoryStmt.run(
          item.id ?? crypto.randomUUID(),
          userId,
          item.subscriptionId,
          item.windowKey,
          item.usedPercent ?? null,
          item.usedCredits ?? null,
          item.provenance,
          new Date(item.capturedAt).toISOString(),
          serverTime,
        );
        if (res.changes > 0) {
          counts.history.accepted += 1;
        } else {
          counts.history.rejected += 1;
          rejections.push({
            type: 'history',
            key: `${item.subscriptionId}:${item.windowKey}:${item.capturedAt}`,
            reason: 'duplicate_history_snapshot',
          });
        }
      }
    });

    const accepted = counts.subscriptions.accepted + counts.windows.accepted + counts.history.accepted;
    const rejected = counts.subscriptions.rejected + counts.windows.rejected + counts.history.rejected;
    return c.json({ accepted, rejected, rejections, counts, serverTime });
  });

  router.get('/v1/sync/pull', requireAuth, (c) => {
    const { userId } = c.get('auth');
    const sinceParam = c.req.query('since');
    let sinceIso: string | undefined;

    if (sinceParam !== undefined && sinceParam !== '') {
      const parsedMs = Date.parse(sinceParam);
      if (Number.isNaN(parsedMs)) {
        return c.json({ error: 'Invalid "since" ISO-8601 timestamp' }, 400);
      }
      sinceIso = new Date(parsedMs).toISOString();
    }

    const subRows = (sinceIso ? pullSubsSinceStmt.all(userId, sinceIso) : pullSubsAllStmt.all(userId)) as unknown as SubscriptionRow[];
    const winRows = (sinceIso ? pullWinsSinceStmt.all(userId, sinceIso) : pullWinsAllStmt.all(userId)) as unknown as WindowRow[];

    return c.json({
      subscriptions: subRows.map(mapSubscriptionRow),
      windows: winRows.map(mapWindowRow),
      serverTime: new Date(config.now()).toISOString(),
    });
  });

  return router;
}
