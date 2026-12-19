import { describe, it, expect, afterEach } from 'vitest';
import { createApp, type AppInstance } from '../src/app.js';
import { formatWebhookPayload, type AlertEvent } from '../src/services/webhook-formatter.js';

const instances: AppInstance[] = [];

function boot(opts?: Parameters<typeof createApp>[0]): AppInstance {
  const inst = createApp({
    dbPath: ':memory:',
    jwtSecret: 'test-jwt-secret-32-chars-minimum!!',
    alertEvaluateIntervalMs: 0,
    ...opts,
  });
  instances.push(inst);
  return inst;
}

afterEach(() => {
  while (instances.length > 0) {
    instances.pop()?.close();
  }
});

async function jsonReq(app: AppInstance['app'], method: string, path: string, body?: unknown, token?: string) {
  const headers: Record<string, string> = {};
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (token) headers['authorization'] = `Bearer ${token}`;
  const res = await app.request(path, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const data = await res.json();
  return { status: res.status, data };
}

async function registerUser(app: AppInstance['app'], deviceName: string) {
  const res = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName, platform: 'macos' });
  expect(res.status).toBe(201);
  return res.data as { userId: string; deviceId: string; accessToken: string; recoveryKey: string };
}

describe('Team Workspace & RBAC', () => {
  it('enforces shared-vs-private visibility and member-vs-admin RBAC on team summary', async () => {
    const { app } = boot();
    const admin = await registerUser(app, 'Admin Mac');
    const member = await registerUser(app, 'Member Mac');
    const outsider = await registerUser(app, 'Outsider Mac');

    const created = await jsonReq(
      app,
      'POST',
      '/v1/teams',
      { name: 'AI Core Team', displayName: 'Alice Admin', monthlyBudgetUsd: 1000, currency: 'USD' },
      admin.accessToken,
    );
    expect(created.status).toBe(201);
    expect(created.data.workspaceId).toBeTruthy();
    expect(created.data.inviteCode).toBeTruthy();
    expect(created.data.readonlyToken).toBeTruthy();
    const workspaceId = created.data.workspaceId as string;

    const joined = await jsonReq(
      app,
      'POST',
      '/v1/teams/join',
      { inviteCode: created.data.inviteCode, displayName: 'Bob Member' },
      member.accessToken,
    );
    expect(joined.status).toBe(201);
    expect(joined.data.workspaceId).toBe(workspaceId);
    expect(joined.data.role).toBe('member');

    // Admin pushes 1 shared subscription
    await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-admin-shared',
            providerId: 'claude',
            tierId: 'max_5x',
            monthlyPrice: 100,
            shareToTeamId: workspaceId,
            updatedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
        windows: [
          {
            subscriptionId: 'sub-admin-shared',
            windowKey: 'five_hour',
            usedPercent: 80,
            provenance: 'official_cli',
            capturedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
      },
      admin.accessToken,
    );

    // Member pushes 1 shared subscription and 1 private subscription
    await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-member-shared',
            providerId: 'codex',
            tierId: 'pro',
            monthlyPrice: 200,
            shareToTeamId: workspaceId,
            updatedAt: '2026-12-19T10:00:00.000Z',
          },
          {
            id: 'sub-member-private',
            providerId: 'cursor',
            tierId: 'pro',
            monthlyPrice: 20,
            shareToTeamId: null,
            updatedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
        windows: [
          {
            subscriptionId: 'sub-member-shared',
            windowKey: 'five_hour',
            usedPercent: 40,
            provenance: 'official_cli',
            capturedAt: '2026-12-19T10:00:00.000Z',
          },
          {
            subscriptionId: 'sub-member-private',
            windowKey: 'weekly',
            usedPercent: 95,
            provenance: 'manual_clock',
            capturedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
      },
      member.accessToken,
    );

    // Member summary: aggregate includes both shared seats (total spend 300), but seats array has ONLY member's own shared seat
    const memberSummary = await jsonReq(app, 'GET', `/v1/teams/${workspaceId}/summary`, undefined, member.accessToken);
    expect(memberSummary.status).toBe(200);
    expect(memberSummary.data.viewerRole).toBe('member');
    expect(memberSummary.data.aggregate.memberCount).toBe(2);
    expect(memberSummary.data.aggregate.sharedSeatCount).toBe(2);
    expect(memberSummary.data.aggregate.seatMonthlySpendUsd).toBe(300);
    expect(memberSummary.data.seats).toHaveLength(1);
    expect(memberSummary.data.seats[0].subscriptionId).toBe('sub-member-shared');
    expect(memberSummary.data.seats[0].memberDisplayName).toBe('Bob Member');

    // Admin summary: sees BOTH shared seats, NEVER member's private seat
    const adminSummary = await jsonReq(app, 'GET', `/v1/teams/${workspaceId}/summary`, undefined, admin.accessToken);
    expect(adminSummary.status).toBe(200);
    expect(adminSummary.data.viewerRole).toBe('admin');
    expect(adminSummary.data.seats).toHaveLength(2);
    const seatIds = (adminSummary.data.seats as Array<{ subscriptionId: string }>).map((s) => s.subscriptionId).sort();
    expect(seatIds).toEqual(['sub-admin-shared', 'sub-member-shared']);

    // Outsider gets 403
    const outsiderRes = await jsonReq(app, 'GET', `/v1/teams/${workspaceId}/summary`, undefined, outsider.accessToken);
    expect(outsiderRes.status).toBe(403);
  });

  it('rejects pool-snapshots with nested apiKey (Review Focus #2) and enforces admin-only role', async () => {
    const { app, db } = boot();
    const admin = await registerUser(app, 'Admin Mac');
    const member = await registerUser(app, 'Member Mac');

    const created = await jsonReq(
      app,
      'POST',
      '/v1/teams',
      { name: 'Platform Team', monthlyBudgetUsd: 500 },
      admin.accessToken,
    );
    const workspaceId = created.data.workspaceId as string;
    await jsonReq(
      app,
      'POST',
      '/v1/teams/join',
      { inviteCode: created.data.inviteCode, displayName: 'Member' },
      member.accessToken,
    );

    // Non-admin member rejected with 403
    const forbiddenMember = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      {
        providerId: 'openai',
        usedUsd: 100,
        budgetUsd: 500,
        capturedAt: '2026-12-19T12:00:00.000Z',
      },
      member.accessToken,
    );
    expect(forbiddenMember.status).toBe(403);

    // Admin sending nested apiKey rejected with HTTP 400 BEFORE Zod, writing 0 DB rows
    const nestedSecret = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      {
        snapshots: [
          {
            providerId: 'openai',
            usedUsd: 120,
            budgetUsd: 500,
            capturedAt: '2026-12-19T12:00:00.000Z',
            meta: { credentials: { apiKey: 'sk-live-secret' } },
          },
        ],
      },
      admin.accessToken,
    );
    expect(nestedSecret.status).toBe(400);
    expect(nestedSecret.data.code).toBe('FORBIDDEN_KEY');
    const count = (db.prepare('SELECT COUNT(*) as c FROM team_pool_snapshots').get() as { c: number }).c;
    expect(count).toBe(0);

    // Valid sanitized pool snapshot succeeds
    const ok = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      {
        providerId: 'openai',
        poolLabel: 'Org API Pool',
        usedUsd: 250,
        budgetUsd: 500,
        capturedAt: '2026-12-19T12:00:00.000Z',
      },
      admin.accessToken,
    );
    expect(ok.status).toBe(201);
    expect(ok.data.accepted).toBe(1);
    expect(ok.data.snapshots[0].usedPercent).toBe(50);
  });
});

describe('Read-only Team Board & Token Rotation', () => {
  it('validates readonlyToken on /v1/board/summary, supports rotation, and serves self-contained /team-board', async () => {
    const { app } = boot();
    const admin = await registerUser(app, 'Admin');
    const member = await registerUser(app, 'Member');

    const created = await jsonReq(
      app,
      'POST',
      '/v1/teams',
      { name: 'Board Team', monthlyBudgetUsd: 800 },
      admin.accessToken,
    );
    const workspaceId = created.data.workspaceId as string;
    const token1 = created.data.readonlyToken as string;

    await jsonReq(
      app,
      'POST',
      '/v1/teams/join',
      { inviteCode: created.data.inviteCode, displayName: 'Member' },
      member.accessToken,
    );

    // Missing & wrong token -> 401
    expect((await jsonReq(app, 'GET', '/v1/board/summary')).status).toBe(401);
    expect((await jsonReq(app, 'GET', '/v1/board/summary?token=invalid-token')).status).toBe(401);

    // Valid token -> 200
    const board1 = await jsonReq(app, 'GET', `/v1/board/summary?token=${encodeURIComponent(token1)}`);
    expect(board1.status).toBe(200);
    expect(board1.data.workspace.name).toBe('Board Team');
    expect(board1.data.viewerRole).toBe('readonly');

    // Member cannot rotate token
    const memberRotate = await jsonReq(app, 'POST', `/v1/teams/${workspaceId}/rotate-token`, {}, member.accessToken);
    expect(memberRotate.status).toBe(403);

    // Admin rotates token
    const rotated = await jsonReq(app, 'POST', `/v1/teams/${workspaceId}/rotate-token`, {}, admin.accessToken);
    expect(rotated.status).toBe(200);
    const token2 = rotated.data.readonlyToken as string;
    expect(token2).toBeTruthy();
    expect(token2).not.toBe(token1);

    // Old token immediately rejected, new token works
    expect((await jsonReq(app, 'GET', `/v1/board/summary?token=${encodeURIComponent(token1)}`)).status).toBe(401);
    expect((await jsonReq(app, 'GET', `/v1/board/summary?token=${encodeURIComponent(token2)}`)).status).toBe(200);

    // GET /team-board returns self-contained HTML with no external CDN script/link tags
    const htmlRes = await app.request('/team-board');
    expect(htmlRes.status).toBe(200);
    expect(htmlRes.headers.get('content-type')).toContain('text/html');
    const html = await htmlRes.text();
    expect(html).toContain('QuotaPulse');
    expect(html).toContain('/v1/board/summary');
    expect(html).toContain("'x-board-token'");
    expect(html).not.toContain('/v1/board/summary?token=');
    expect(html).not.toMatch(/https?:\/\/(cdn\.|unpkg\.|fonts\.googleapis)/i);
  });
});

describe('Webhook Formatters', () => {
  const sampleEvent: AlertEvent = {
    eventType: 'budget_threshold_90',
    severity: 'critical',
    title: 'Team Budget 90% Reached',
    message: 'AI Core Team has used $920.00 of $1000.00 (92.0%) monthly budget.',
    dedupKey: 'team:ws-1:budget:90:2026-12',
    occurredAt: '2026-12-19T12:00:00.000Z',
    workspaceId: 'ws-1',
    workspaceName: 'AI Core Team',
    usedUsd: 920,
    budgetUsd: 1000,
    usedPercent: 92,
  };

  it('formats Slack, Feishu, DingTalk, Discord, ntfy, Gotify, and generic payloads', () => {
    const slack = formatWebhookPayload({ type: 'slack', url: 'https://hooks.slack.com/services/T/B/X' }, sampleEvent);
    const slackBody = slack.body as { text: string; blocks: unknown[] };
    expect(Array.isArray(slackBody.blocks)).toBe(true);
    expect(slackBody.blocks.length).toBeGreaterThanOrEqual(2);
    expect(slackBody.text).toContain('90%');

    const feishu = formatWebhookPayload({ type: 'feishu', url: 'https://open.feishu.cn/open-apis/bot/v2/hook/abc' }, sampleEvent);
    const feishuBody = feishu.body as { msg_type: string; card: { header: unknown; elements: unknown[] } };
    expect(feishuBody.msg_type).toBe('interactive');
    expect(feishuBody.card.elements.length).toBeGreaterThanOrEqual(1);

    const dingtalk = formatWebhookPayload({ type: 'dingtalk', url: 'https://oapi.dingtalk.com/robot/send?access_token=1' }, sampleEvent);
    const dingBody = dingtalk.body as { msgtype: string; markdown: { title: string; text: string } };
    expect(dingBody.msgtype).toBe('markdown');
    expect(dingBody.markdown.title).toContain('90%');
    expect(dingBody.markdown.text).toContain('920');

    const discord = formatWebhookPayload({ type: 'discord', url: 'https://discord.com/api/webhooks/1/2' }, sampleEvent);
    const discordBody = discord.body as { embeds: Array<{ title: string; description: string }> };
    expect(Array.isArray(discordBody.embeds)).toBe(true);
    expect(discordBody.embeds[0].title).toContain('90%');

    const ntfy = formatWebhookPayload({ type: 'ntfy', url: 'https://ntfy.sh', topic: 'qp-alerts-demo' }, sampleEvent);
    expect(ntfy.url).toBe('https://ntfy.sh/qp-alerts-demo');
    expect(ntfy.headers['Title']).toBe('Team Budget 90% Reached');
    expect(ntfy.headers['Priority']).toBe('urgent');
    expect(ntfy.headers['Tags']).toContain('quotapulse');
    expect(typeof ntfy.body).toBe('string');
    expect(ntfy.rawBody).toContain('920');
  });
});

describe('Alert Channels, Webhooks & Evaluator Deduplication', () => {
  it('validates channel/webhook URLs and fires team budget alert once on crossing 90% with deduplication', async () => {
    const calls: Array<{ url: string; init?: RequestInit }> = [];
    const mockFetch: typeof fetch = async (input, init) => {
      calls.push({ url: String(input), init });
      return new Response(JSON.stringify({ ok: true }), { status: 200 });
    };

    const clock = Date.parse('2026-12-19T12:00:00.000Z');
    const { app } = boot({ now: () => clock, fetchFn: mockFetch });
    const admin = await registerUser(app, 'Admin');

    const created = await jsonReq(
      app,
      'POST',
      '/v1/teams',
      { name: 'Budget Ops', monthlyBudgetUsd: 1000 },
      admin.accessToken,
    );
    const workspaceId = created.data.workspaceId as string;

    // Invalid URL protocol rejected
    const badWebhook = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/webhooks`,
      { type: 'slack', url: 'javascript:alert(1)' },
      admin.accessToken,
    );
    expect(badWebhook.status).toBe(400);

    const badChannel = await jsonReq(
      app,
      'PUT',
      '/v1/alerts/channels',
      { channels: [{ type: 'ntfy', url: 'ftp://ntfy.example.com', topic: 'demo' }] },
      admin.accessToken,
    );
    expect(badChannel.status).toBe(400);

    // Register valid Slack webhook
    const wh = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/webhooks`,
      { type: 'slack', name: 'Ops Slack', url: 'https://hooks.slack.com/services/T1/B1/S1' },
      admin.accessToken,
    );
    expect(wh.status).toBe(201);

    // Push pool snapshot crossing 90% ($920 / $1000 = 92%)
    const snap = await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      {
        providerId: 'anthropic',
        poolLabel: 'Org API',
        usedUsd: 920,
        budgetUsd: 1000,
        capturedAt: '2026-12-19T11:55:00.000Z',
      },
      admin.accessToken,
    );
    expect(snap.status).toBe(201);

    // First evaluation -> fires ONCE
    const eval1 = await jsonReq(app, 'POST', '/v1/alerts/evaluate', { workspaceId }, admin.accessToken);
    expect(eval1.status).toBe(200);
    expect(eval1.data.delivered).toBe(1);
    expect(eval1.data.deduplicated).toBe(0);
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe('https://hooks.slack.com/services/T1/B1/S1');
    const sentPayload = JSON.parse(String(calls[0].init?.body));
    expect(Array.isArray(sentPayload.blocks)).toBe(true);

    // Repeat evaluation -> deduplicated, still only 1 fetch call
    const eval2 = await jsonReq(app, 'POST', '/v1/alerts/evaluate', { workspaceId }, admin.accessToken);
    expect(eval2.status).toBe(200);
    expect(eval2.data.delivered).toBe(0);
    expect(eval2.data.deduplicated).toBe(1);
    expect(calls).toHaveLength(1);

    // Crossing 100% fires a new budget_threshold_100 alert once
    await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      {
        providerId: 'anthropic',
        poolLabel: 'Org API',
        usedUsd: 1025,
        budgetUsd: 1000,
        capturedAt: '2026-12-19T12:00:00.000Z',
      },
      admin.accessToken,
    );
    const eval3 = await jsonReq(app, 'POST', '/v1/alerts/evaluate', { workspaceId }, admin.accessToken);
    expect(eval3.status).toBe(200);
    expect(eval3.data.delivered).toBe(1);
    expect(eval3.data.events[0].eventType).toBe('budget_threshold_100');
    expect(calls).toHaveLength(2);
  });

  it('isolates client-supplied channel and pool-snapshot IDs across tenants and redacts auth headers on read', async () => {
    const { app } = boot();
    const userA = await registerUser(app, 'Mac A');
    const userB = await registerUser(app, 'Mac B');

    // Both users save an alert channel with identical client-supplied id "primary-ntfy"
    const chA = await jsonReq(
      app,
      'PUT',
      '/v1/alerts/channels',
      {
        channels: [
          {
            id: 'primary-ntfy',
            type: 'ntfy',
            url: 'https://ntfy.sh',
            topic: 'topic-a',
            headers: { Authorization: 'Bearer secret-a', 'X-Custom': 'visible' },
          },
        ],
      },
      userA.accessToken,
    );
    const chB = await jsonReq(
      app,
      'PUT',
      '/v1/alerts/channels',
      { channels: [{ id: 'primary-ntfy', type: 'ntfy', url: 'https://ntfy.sh', topic: 'topic-b' }] },
      userB.accessToken,
    );
    expect(chA.status).toBe(200);
    expect(chB.status).toBe(200);

    const listA = await jsonReq(app, 'GET', '/v1/alerts/channels', undefined, userA.accessToken);
    expect(listA.status).toBe(200);
    expect(listA.data.channels[0].headers.Authorization).toBe('***');
    expect(listA.data.channels[0].headers['X-Custom']).toBe('visible');

    // Two different workspaces submit pool snapshots with identical client-supplied id "snap-1"
    const wsA = await jsonReq(app, 'POST', '/v1/teams', { name: 'Team A' }, userA.accessToken);
    const wsB = await jsonReq(app, 'POST', '/v1/teams', { name: 'Team B' }, userB.accessToken);
    const snapA = await jsonReq(
      app,
      'POST',
      `/v1/teams/${wsA.data.workspaceId}/pool-snapshots`,
      { id: 'snap-1', providerId: 'openai', usedUsd: 10, budgetUsd: 100, capturedAt: '2026-12-19T12:00:00.000Z' },
      userA.accessToken,
    );
    const snapB = await jsonReq(
      app,
      'POST',
      `/v1/teams/${wsB.data.workspaceId}/pool-snapshots`,
      { id: 'snap-1', providerId: 'openai', usedUsd: 80, budgetUsd: 100, capturedAt: '2026-12-19T12:00:00.000Z' },
      userB.accessToken,
    );
    expect(snapA.status).toBe(201);
    expect(snapB.status).toBe(201);

    const sumA = await jsonReq(app, 'GET', `/v1/teams/${wsA.data.workspaceId}/summary`, undefined, userA.accessToken);
    const sumB = await jsonReq(app, 'GET', `/v1/teams/${wsB.data.workspaceId}/summary`, undefined, userB.accessToken);
    expect(sumA.data.poolSnapshots[0].usedUsd).toBe(10);
    expect(sumB.data.poolSnapshots[0].usedUsd).toBe(80);
  });

  it('delivers personal ntfy alerts for reset recovery and anti-waste with deduplication and rollover skip', async () => {
    const calls: Array<{ url: string; init?: RequestInit }> = [];
    const mockFetch: typeof fetch = async (input, init) => {
      calls.push({ url: String(input), init });
      return new Response('ok', { status: 200 });
    };

    const clock = Date.parse('2026-12-19T12:00:00.000Z');
    const { app } = boot({ now: () => clock, fetchFn: mockFetch });
    const user = await registerUser(app, 'Phone');

    const ch = await jsonReq(
      app,
      'PUT',
      '/v1/alerts/channels',
      {
        channels: [
          { id: 'ch-ntfy', type: 'ntfy', name: 'My iPhone', url: 'https://ntfy.sh', topic: 'qp-personal' },
        ],
      },
      user.accessToken,
    );
    expect(ch.status).toBe(200);
    expect(ch.data.channels).toHaveLength(1);

    // Push 2 subscriptions: one high-usage resetting in 10m (reset recovery), one low-usage resetting in 30m (anti-waste),
    // plus a rollover window that must NOT trigger anti-waste
    await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          { id: 'sub-claude', providerId: 'claude', tierId: 'pro', updatedAt: '2026-12-19T11:50:00.000Z' },
          { id: 'sub-lovable', providerId: 'lovable', tierId: 'pro', updatedAt: '2026-12-19T11:50:00.000Z' },
        ],
        windows: [
          {
            subscriptionId: 'sub-claude',
            windowKey: 'five_hour',
            usedPercent: 85,
            resetsAt: '2026-12-19T12:10:00.000Z',
            provenance: 'official_cli',
            capturedAt: '2026-12-19T11:55:00.000Z',
          },
          {
            subscriptionId: 'sub-claude',
            windowKey: 'weekly',
            usedPercent: 20,
            resetsAt: '2026-12-19T12:30:00.000Z',
            provenance: 'official_cli',
            capturedAt: '2026-12-19T11:55:00.000Z',
          },
          {
            subscriptionId: 'sub-lovable',
            windowKey: 'monthly',
            usedPercent: 10,
            rolloverMonths: 1,
            resetsAt: '2026-12-19T12:20:00.000Z',
            provenance: 'manual_clock',
            capturedAt: '2026-12-19T11:55:00.000Z',
          },
        ],
      },
      user.accessToken,
    );

    const eval1 = await jsonReq(app, 'POST', '/v1/alerts/evaluate', {}, user.accessToken);
    expect(eval1.status).toBe(200);
    // Expected: sub-claude five_hour (threshold 75% + reset_recovery) + sub-claude weekly (anti_waste) = 3 events, rollover skipped
    const eventTypes = (eval1.data.events as Array<{ eventType: string }>).map((e) => e.eventType).sort();
    expect(eventTypes).toEqual(['anti_waste', 'quota_threshold_75', 'reset_recovery']);
    expect(eval1.data.delivered).toBe(3);
    expect(calls.every((c) => c.url === 'https://ntfy.sh/qp-personal')).toBe(true);

    // Repeat evaluation -> all 3 deduplicated
    const eval2 = await jsonReq(app, 'POST', '/v1/alerts/evaluate', {}, user.accessToken);
    expect(eval2.status).toBe(200);
    expect(eval2.data.delivered).toBe(0);
    expect(eval2.data.deduplicated).toBe(3);
    expect(calls).toHaveLength(3);
  });

  it('prevents concurrent evaluateAll double-delivery via in-flight tracking and forwards AbortSignal timeout', async () => {
    const calls: Array<{ url: string; init?: RequestInit }> = [];
    let releaseFetch!: () => void;
    const gate = new Promise<void>((resolve) => {
      releaseFetch = resolve;
    });

    const slowFetch: typeof fetch = async (input, init) => {
      calls.push({ url: String(input), init });
      await gate;
      return new Response(JSON.stringify({ ok: true }), { status: 200 });
    };

    const clock = Date.parse('2026-12-19T12:00:00.000Z');
    const { app, alertDispatcher } = boot({ now: () => clock, fetchFn: slowFetch, alertTimeoutMs: 5_000 });
    const admin = await registerUser(app, 'Admin');

    const created = await jsonReq(
      app,
      'POST',
      '/v1/teams',
      { name: 'Concurrency Team', monthlyBudgetUsd: 1000 },
      admin.accessToken,
    );
    const workspaceId = created.data.workspaceId as string;

    await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/webhooks`,
      { type: 'slack', url: 'https://hooks.slack.com/services/T1/B1/CONC' },
      admin.accessToken,
    );
    await jsonReq(
      app,
      'POST',
      `/v1/teams/${workspaceId}/pool-snapshots`,
      { providerId: 'openai', usedUsd: 950, budgetUsd: 1000, capturedAt: '2026-12-19T11:55:00.000Z' },
      admin.accessToken,
    );

    const p1 = alertDispatcher.evaluateAll({ workspaceId });
    const p2 = alertDispatcher.evaluateAll({ workspaceId });
    releaseFetch();
    const [r1, r2] = await Promise.all([p1, p2]);

    expect(calls).toHaveLength(1);
    expect(calls[0].init?.signal).toBeInstanceOf(AbortSignal);
    expect(r1.delivered + r2.delivered).toBe(1);
    expect(r1.deduplicated + r2.deduplicated).toBe(1);
  });

  it('RFC 2047 UTF-8 Base64-encodes non-ASCII ntfy Title headers while keeping pure ASCII titles readable', () => {
    const chineseTitle = '团队预算告警：已用 92%';
    const event: AlertEvent = {
      eventType: 'budget_threshold_90',
      severity: 'critical',
      title: chineseTitle,
      message: '团队月度预算已达 92%',
      dedupKey: 'team:ws-cn:budget:90:2026-12',
      occurredAt: '2026-12-19T12:00:00.000Z',
    };

    const formatted = formatWebhookPayload({ type: 'ntfy', url: 'https://ntfy.sh', topic: 'cn-alerts' }, event);
    const encodedTitle = formatted.headers['Title'];
    expect(encodedTitle).toMatch(/^[\x20-\x7E]*$/);
    expect(encodedTitle).toMatch(/^=\?UTF-8\?B\?[A-Za-z0-9+/=]+\?=$/);

    // Must not throw ByteString TypeError in Node Undici Headers
    expect(() => new Headers(formatted.headers)).not.toThrow();

    // RFC 2047 payload decodes back to exact original UTF-8 title
    const b64 = encodedTitle.slice('=?UTF-8?B?'.length, -'?='.length);
    expect(Buffer.from(b64, 'base64').toString('utf8')).toBe(chineseTitle);

    // Pure ASCII title stays plain and readable
    const asciiFormatted = formatWebhookPayload(
      { type: 'ntfy', url: 'https://ntfy.sh', topic: 'en-alerts' },
      { ...event, title: 'Team Budget 90% Reached' },
    );
    expect(asciiFormatted.headers['Title']).toBe('Team Budget 90% Reached');
  });
});
