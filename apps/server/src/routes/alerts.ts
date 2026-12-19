import crypto from 'node:crypto';
import { Hono } from 'hono';
import { z } from 'zod';
import type { ServerConfig } from '../config.js';
import { runInTransaction, type ServerDatabase } from '../db/database.js';
import type { AlertDispatcher } from '../services/alert-dispatcher.js';
import { isValidHttpUrl } from '../services/webhook-formatter.js';
import { createBearerAuth, type AuthEnv } from './auth.js';
import type { TeamRole } from './teams.js';

const HttpUrlSchema = z.string().trim().min(1).max(2048).refine(isValidHttpUrl, {
  message: 'URL must be a valid http: or https: URL',
});

const HeaderStringSchema = z
  .string()
  .min(1)
  .max(1024)
  .refine((v) => !/[\r\n]/.test(v), { message: 'Header value cannot contain newlines' });

const PersonalChannelSchema = z.object({
  id: z.string().trim().min(1).max(128).optional(),
  type: z.enum(['ntfy', 'gotify', 'webhook', 'fcm', 'apns']),
  name: z.string().trim().max(120).optional(),
  url: HttpUrlSchema,
  topic: z.string().trim().min(1).max(128).optional(),
  headers: z.record(z.string().min(1).max(128).refine((k) => !/[\r\n]/.test(k)), HeaderStringSchema).optional(),
  enabled: z.boolean().optional().default(true),
});

const PutChannelsSchema = z
  .object({
    channels: z.array(PersonalChannelSchema).max(20),
  })
  .refine(
    (data) => {
      const ids = data.channels.map((ch) => ch.id).filter((id): id is string => Boolean(id));
      return new Set(ids).size === ids.length;
    },
    { message: 'Duplicate channel id in request' },
  );

function redactHeaders(rawJson: string | null): Record<string, string> | null {
  if (!rawJson) return null;
  const parsed = JSON.parse(rawJson) as Record<string, string>;
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(parsed)) {
    out[k] = /authorization|token|key|secret/i.test(k) ? '***' : v;
  }
  return out;
}

const CreateTeamWebhookSchema = z.object({
  type: z.enum(['slack', 'feishu', 'dingtalk', 'discord', 'generic']),
  name: z.string().trim().max(120).optional(),
  url: HttpUrlSchema,
  events: z.array(z.string().min(1).max(64)).max(20).optional(),
  enabled: z.boolean().optional().default(true),
});

const EvaluateAlertsSchema = z.object({
  workspaceId: z.string().trim().min(1).max(128).optional(),
});

async function readJsonBody(req: { text(): Promise<string> }): Promise<{ ok: true; data: unknown } | { ok: false }> {
  const text = await req.text();
  if (!text.trim()) return { ok: true, data: {} };
  try {
    return { ok: true, data: JSON.parse(text) };
  } catch {
    return { ok: false };
  }
}

export function createAlertRoutes(
  db: ServerDatabase,
  config: ServerConfig,
  dispatcher: AlertDispatcher,
): Hono<AuthEnv> {
  const router = new Hono<AuthEnv>();
  const requireAuth = createBearerAuth(db, config);

  const listChannelsStmt = db.prepare(`
    SELECT id, channel_type, name, url, topic, headers_json, enabled, created_at, updated_at
    FROM alert_channels
    WHERE user_id = ?
    ORDER BY created_at ASC
  `);
  const deleteUserChannelsStmt = db.prepare('DELETE FROM alert_channels WHERE user_id = ?');
  const insertChannelStmt = db.prepare(`
    INSERT INTO alert_channels (
      id, user_id, channel_type, name, url, topic, headers_json, enabled, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);

  const findMemberStmt = db.prepare(
    'SELECT role FROM team_members WHERE workspace_id = ? AND user_id = ?',
  );
  const insertWebhookStmt = db.prepare(`
    INSERT INTO team_webhooks (
      id, workspace_id, channel_type, name, url, events_json, enabled,
      created_by_user_id, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const listWebhooksStmt = db.prepare(`
    SELECT id, workspace_id, channel_type, name, url, events_json, enabled, created_at, updated_at
    FROM team_webhooks
    WHERE workspace_id = ?
    ORDER BY created_at ASC
  `);
  const deleteWebhookStmt = db.prepare(
    'DELETE FROM team_webhooks WHERE id = ? AND workspace_id = ?',
  );

  router.get('/v1/alerts/channels', requireAuth, (c) => {
    const { userId } = c.get('auth');
    const rows = listChannelsStmt.all(userId) as Array<{
      id: string;
      channel_type: string;
      name: string | null;
      url: string;
      topic: string | null;
      headers_json: string | null;
      enabled: number;
      created_at: string;
      updated_at: string;
    }>;
    return c.json({
      channels: rows.map((r) => ({
        id: r.id,
        type: r.channel_type,
        name: r.name,
        url: r.url,
        topic: r.topic,
        headers: redactHeaders(r.headers_json),
        enabled: r.enabled === 1,
        createdAt: r.created_at,
        updatedAt: r.updated_at,
      })),
    });
  });

  router.put('/v1/alerts/channels', requireAuth, async (c) => {
    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);
    const parsed = PutChannelsSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { userId } = c.get('auth');
    const nowIso = new Date(config.now()).toISOString();
    const saved: Array<Record<string, unknown>> = [];

    runInTransaction(db, () => {
      deleteUserChannelsStmt.run(userId);
      for (const ch of parsed.data.channels) {
        const id = ch.id ?? crypto.randomUUID();
        insertChannelStmt.run(
          id,
          userId,
          ch.type,
          ch.name ?? null,
          ch.url,
          ch.topic ?? null,
          ch.headers ? JSON.stringify(ch.headers) : null,
          ch.enabled ? 1 : 0,
          nowIso,
          nowIso,
        );
        saved.push({
          id,
          type: ch.type,
          name: ch.name ?? null,
          url: ch.url,
          topic: ch.topic ?? null,
          enabled: ch.enabled,
          updatedAt: nowIso,
        });
      }
    });

    return c.json({ channels: saved });
  });

  return mountWebhookAndEvalRoutes(router, dispatcher, {
    requireAuth,
    config,
    findMemberStmt,
    insertWebhookStmt,
    listWebhooksStmt,
    deleteWebhookStmt,
  });
}

function mountWebhookAndEvalRoutes(
  router: Hono<AuthEnv>,
  dispatcher: AlertDispatcher,
  deps: {
    requireAuth: ReturnType<typeof createBearerAuth>;
    config: ServerConfig;
    findMemberStmt: ReturnType<ServerDatabase['prepare']>;
    insertWebhookStmt: ReturnType<ServerDatabase['prepare']>;
    listWebhooksStmt: ReturnType<ServerDatabase['prepare']>;
    deleteWebhookStmt: ReturnType<ServerDatabase['prepare']>;
  },
): Hono<AuthEnv> {
  router.get('/v1/teams/:id/webhooks', deps.requireAuth, (c) => {
    const workspaceId = c.req.param('id');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member || member.role !== 'admin') {
      return c.json({ error: 'Admin role required to view team webhooks' }, 403);
    }

    const rows = deps.listWebhooksStmt.all(workspaceId) as Array<{
      id: string;
      workspace_id: string;
      channel_type: string;
      name: string | null;
      url: string;
      events_json: string | null;
      enabled: number;
      created_at: string;
      updated_at: string;
    }>;
    return c.json({
      webhooks: rows.map((r) => ({
        id: r.id,
        workspaceId: r.workspace_id,
        type: r.channel_type,
        name: r.name,
        url: r.url,
        events: r.events_json ? JSON.parse(r.events_json) : null,
        enabled: r.enabled === 1,
        createdAt: r.created_at,
        updatedAt: r.updated_at,
      })),
    });
  });

  router.post('/v1/teams/:id/webhooks', deps.requireAuth, async (c) => {
    const workspaceId = c.req.param('id');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member || member.role !== 'admin') {
      return c.json({ error: 'Admin role required to manage team webhooks' }, 403);
    }

    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);
    const parsed = CreateTeamWebhookSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const id = crypto.randomUUID();
    const nowIso = new Date(deps.config.now()).toISOString();
    deps.insertWebhookStmt.run(
      id,
      workspaceId,
      parsed.data.type,
      parsed.data.name ?? null,
      parsed.data.url,
      parsed.data.events ? JSON.stringify(parsed.data.events) : null,
      parsed.data.enabled ? 1 : 0,
      userId,
      nowIso,
      nowIso,
    );

    return c.json(
      {
        id,
        workspaceId,
        type: parsed.data.type,
        name: parsed.data.name ?? null,
        url: parsed.data.url,
        events: parsed.data.events ?? null,
        enabled: parsed.data.enabled,
        createdAt: nowIso,
      },
      201,
    );
  });

  router.delete('/v1/teams/:id/webhooks/:webhookId', deps.requireAuth, (c) => {
    const workspaceId = c.req.param('id');
    const webhookId = c.req.param('webhookId');
    const { userId } = c.get('auth');
    const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
    if (!member || member.role !== 'admin') {
      return c.json({ error: 'Admin role required to delete team webhooks' }, 403);
    }

    const res = deps.deleteWebhookStmt.run(webhookId, workspaceId);
    if (res.changes === 0) {
      return c.json({ error: 'Webhook not found' }, 404);
    }
    return c.json({ deleted: true, id: webhookId });
  });

  router.post('/v1/alerts/evaluate', deps.requireAuth, async (c) => {
    const raw = await readJsonBody(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);
    const parsed = EvaluateAlertsSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { userId } = c.get('auth');
    const workspaceId = parsed.data.workspaceId;
    if (workspaceId) {
      const member = deps.findMemberStmt.get(workspaceId, userId) as { role: TeamRole } | undefined;
      if (!member) {
        return c.json({ error: 'Workspace membership required' }, 403);
      }
    }

    const evaluation = await dispatcher.evaluateAll({ userId, workspaceId });
    return c.json(evaluation);
  });

  return router;
}
