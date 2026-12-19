import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, it, expect, afterEach } from 'vitest';
import { createApp, type AppInstance } from '../src/app.js';
import { resolveConfig } from '../src/config.js';
import { createBearerAuth } from '../src/routes/auth.js';
import { assertNoForbiddenKeys, ForbiddenKeyError } from '../src/security/sanitize.js';

const instances: AppInstance[] = [];

function boot(opts?: Parameters<typeof createApp>[0]): AppInstance {
  const inst = createApp({ dbPath: ':memory:', jwtSecret: 'test-jwt-secret-32-chars-minimum!!', ...opts });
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

describe('Health & Auth', () => {
  it('returns ok from GET /health', async () => {
    const { app } = boot();
    const res = await jsonReq(app, 'GET', '/health');
    expect(res.status).toBe(200);
    expect(res.data.status).toBe('ok');
    expect(typeof res.data.serverTime).toBe('string');
  });

  it('registers openly and lists devices with Bearer auth', async () => {
    const { app } = boot({ registrationMode: 'open' });
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', {
      deviceName: 'MacBook Pro',
      platform: 'macos',
    });
    expect(reg.status).toBe(201);
    expect(reg.data.userId).toBeTruthy();
    expect(reg.data.deviceId).toBeTruthy();
    expect(reg.data.accessToken).toBeTruthy();
    expect(reg.data.recoveryKey).toBeTruthy();

    const unauth = await jsonReq(app, 'GET', '/v1/devices');
    expect(unauth.status).toBe(401);

    const devs = await jsonReq(app, 'GET', '/v1/devices', undefined, reg.data.accessToken);
    expect(devs.status).toBe(200);
    expect(devs.data.devices).toHaveLength(1);
    expect(devs.data.devices[0].deviceName).toBe('MacBook Pro');
  });

  it('enforces invite_only registration mode', async () => {
    const { app } = boot({ registrationMode: 'invite_only', serverInviteCode: 'QP-INVITE-99' });
    const missing = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'A', platform: 'ios' });
    expect(missing.status).toBe(403);

    const wrong = await jsonReq(app, 'POST', '/v1/auth/register', {
      deviceName: 'A',
      platform: 'ios',
      inviteCode: 'WRONG',
    });
    expect(wrong.status).toBe(403);

    const ok = await jsonReq(app, 'POST', '/v1/auth/register', {
      deviceName: 'A',
      platform: 'ios',
      inviteCode: 'QP-INVITE-99',
    });
    expect(ok.status).toBe(201);
    expect(ok.data.accessToken).toBeTruthy();
  });

  it('pairs a second device via 6-digit code and rejects reuse or expiry', async () => {
    let clock = Date.parse('2026-12-19T10:00:00.000Z');
    const { app } = boot({ now: () => clock });
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Desktop', platform: 'macos' });

    const codeRes = await jsonReq(app, 'POST', '/v1/auth/pairing-code', {}, reg.data.accessToken);
    expect(codeRes.status).toBe(201);
    expect(codeRes.data.code).toMatch(/^\d{6}$/);
    expect(codeRes.data.expiresAt).toBe('2026-12-19T10:05:00.000Z');

    const pair = await jsonReq(app, 'POST', '/v1/auth/pair', {
      code: codeRes.data.code,
      deviceName: 'iPhone 16',
      platform: 'ios',
    });
    expect(pair.status).toBe(201);
    expect(pair.data.userId).toBe(reg.data.userId);
    expect(pair.data.deviceId).not.toBe(reg.data.deviceId);
    expect(pair.data.accessToken).toBeTruthy();

    // Reuse must fail
    const reuse = await jsonReq(app, 'POST', '/v1/auth/pair', {
      code: codeRes.data.code,
      deviceName: 'iPad',
      platform: 'ios',
    });
    expect(reuse.status).toBe(401);

    // Device list shows both
    const devs = await jsonReq(app, 'GET', '/v1/devices', undefined, pair.data.accessToken);
    expect(devs.status).toBe(200);
    expect(devs.data.devices).toHaveLength(2);

    // Expired code must be rejected
    const code2 = await jsonReq(app, 'POST', '/v1/auth/pairing-code', {}, reg.data.accessToken);
    clock += 5 * 60 * 1000 + 1000;
    const expired = await jsonReq(app, 'POST', '/v1/auth/pair', {
      code: code2.data.code,
      deviceName: 'Late Phone',
      platform: 'android',
    });
    expect(expired.status).toBe(401);
  });
});

describe('Sanitizer (Review Focus #2)', () => {
  it('detects forbidden keys recursively in objects and arrays', () => {
    expect(() => assertNoForbiddenKeys({ ok: true, nested: [{ safe: 1 }] })).not.toThrow();
    const cases = [
      { accessToken: 'a' },
      { nested: { cookie: 'c' } },
      { windows: [{ meta: { sessionKey: 'x' } }] },
      { windows: [{ meta: { items: [{ api_key: 'sk' }] } }] },
      { deep: [[{ Authorization: 'Bearer x' }]] },
      { config: { userPassword: '123' } },
      { logs: [{ promptText: 'hi' }] },
      { vault: { clientSecret: 's' } },
    ];
    for (const payload of cases) {
      expect(() => assertNoForbiddenKeys(payload)).toThrow(ForbiddenKeyError);
    }
  });

  it('rejects sync push with deeply nested forbidden key with HTTP 400 and writes zero DB rows', async () => {
    const { app, db } = boot();
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });

    const res = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-claude',
            providerId: 'claude',
            tierId: 'pro',
            updatedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
        windows: [
          {
            subscriptionId: 'sub-claude',
            windowKey: 'five_hour',
            provenance: 'official_cli',
            usedPercent: 42,
            capturedAt: '2026-12-19T10:00:00.000Z',
            meta: { sessionKey: 'x' },
          },
        ],
        history: [
          {
            subscriptionId: 'sub-claude',
            windowKey: 'five_hour',
            usedPercent: 42,
            capturedAt: '2026-12-19T10:00:00.000Z',
          },
        ],
      },
      reg.data.accessToken,
    );

    expect(res.status).toBe(400);
    expect(res.data.code).toBe('FORBIDDEN_KEY');

    const subCount = (db.prepare('SELECT COUNT(*) as c FROM subscriptions').get() as { c: number }).c;
    const winCount = (db.prepare('SELECT COUNT(*) as c FROM quota_windows').get() as { c: number }).c;
    const histCount = (db.prepare('SELECT COUNT(*) as c FROM usage_history').get() as { c: number }).c;
    expect(subCount).toBe(0);
    expect(winCount).toBe(0);
    expect(histCount).toBe(0);
  });
});

describe('Sync Round-trip & Provenance Priority (Review Focus #4)', () => {
  it('round-trips subscriptions, windows, and history with incremental since filtering', async () => {
    let clock = Date.parse('2026-12-19T12:00:00.000Z');
    const { app } = boot({ now: () => clock });
    const regA = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });
    const regB = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Other', platform: 'ios' });

    const beforePush = '2026-12-19T11:59:59.000Z';
    const push1 = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-1',
            providerId: 'claude',
            tierId: 'max_5x',
            monthlyPrice: 100,
            currency: 'USD',
            billingDay: 15,
            sourceMode: 'auto_desktop',
            updatedAt: '2026-12-19T12:00:00.000Z',
          },
        ],
        windows: [
          {
            subscriptionId: 'sub-1',
            windowKey: 'five_hour',
            windowType: 'rolling_from_first_use',
            usedPercent: 35,
            resetsAt: '2026-12-19T15:00:00.000Z',
            provenance: 'official_cli',
            capturedAt: '2026-12-19T12:00:00.000Z',
          },
        ],
        history: [
          {
            subscriptionId: 'sub-1',
            windowKey: 'five_hour',
            usedPercent: 35,
            provenance: 'official_cli',
            capturedAt: '2026-12-19T12:00:00.000Z',
          },
        ],
      },
      regA.data.accessToken,
    );

    expect(push1.status).toBe(200);
    expect(push1.data.accepted).toBe(3);
    expect(push1.data.rejected).toBe(0);
    expect(push1.data.serverTime).toBe('2026-12-19T12:00:00.000Z');

    const pullAll = await jsonReq(
      app,
      'GET',
      `/v1/sync/pull?since=${encodeURIComponent(beforePush)}`,
      undefined,
      regA.data.accessToken,
    );
    expect(pullAll.status).toBe(200);
    expect(pullAll.data.subscriptions).toHaveLength(1);
    expect(pullAll.data.subscriptions[0].tierId).toBe('max_5x');
    expect(pullAll.data.windows).toHaveLength(1);
    expect(pullAll.data.windows[0].usedPercent).toBe(35);

    // Pull at serverTime returns empty delta
    const pullEmpty = await jsonReq(
      app,
      'GET',
      `/v1/sync/pull?since=${encodeURIComponent(push1.data.serverTime)}`,
      undefined,
      regA.data.accessToken,
    );
    expect(pullEmpty.status).toBe(200);
    expect(pullEmpty.data.subscriptions).toHaveLength(0);
    expect(pullEmpty.data.windows).toHaveLength(0);

    // User B cannot see User A data
    const pullB = await jsonReq(app, 'GET', '/v1/sync/pull', undefined, regB.data.accessToken);
    expect(pullB.status).toBe(200);
    expect(pullB.data.subscriptions).toHaveLength(0);
    expect(pullB.data.windows).toHaveLength(0);

    // Advance clock and push an update
    clock += 60_000;
    await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        windows: [
          {
            subscriptionId: 'sub-1',
            windowKey: 'five_hour',
            usedPercent: 50,
            provenance: 'official_cli',
            capturedAt: '2026-12-19T12:01:00.000Z',
          },
        ],
      },
      regA.data.accessToken,
    );

    const pullDelta = await jsonReq(
      app,
      'GET',
      `/v1/sync/pull?since=${encodeURIComponent(push1.data.serverTime)}`,
      undefined,
      regA.data.accessToken,
    );
    expect(pullDelta.data.subscriptions).toHaveLength(0);
    expect(pullDelta.data.windows).toHaveLength(1);
    expect(pullDelta.data.windows[0].usedPercent).toBe(50);
  });

  it('prevents lower-trust manual_clock from overwriting fresh (<2h) official_cli, allows >2h supersede', async () => {
    const { app } = boot();
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });
    const baseTime = Date.parse('2026-12-19T10:00:00.000Z');

    // 1. Push official_cli at T=0
    const p1 = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        windows: [
          {
            subscriptionId: 'sub-codex',
            windowKey: 'five_hour',
            usedPercent: 60,
            provenance: 'official_cli',
            capturedAt: new Date(baseTime).toISOString(),
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(p1.data.accepted).toBe(1);

    // 2. Push manual_clock at T + 30m (<2h) -> must be REJECTED
    const p2 = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        windows: [
          {
            subscriptionId: 'sub-codex',
            windowKey: 'five_hour',
            usedPercent: 10,
            provenance: 'manual_clock',
            capturedAt: new Date(baseTime + 30 * 60 * 1000).toISOString(),
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(p2.status).toBe(200);
    expect(p2.data.accepted).toBe(0);
    expect(p2.data.rejected).toBe(1);

    // 3. Push manual_clock at exact T + 2h (7200_000 ms, not strictly > 2h) -> still REJECTED
    const pExact = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        windows: [
          {
            subscriptionId: 'sub-codex',
            windowKey: 'five_hour',
            usedPercent: 15,
            provenance: 'manual_clock',
            capturedAt: new Date(baseTime + 7_200_000).toISOString(),
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(pExact.data.accepted).toBe(0);
    expect(pExact.data.rejected).toBe(1);

    const midPull = await jsonReq(app, 'GET', '/v1/sync/pull', undefined, reg.data.accessToken);
    expect(midPull.data.windows[0].provenance).toBe('official_cli');
    expect(midPull.data.windows[0].usedPercent).toBe(60);

    // 4. Push manual_clock at T + 2h 1m (>2h) -> MUST supersede stale official_cli
    const p3 = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        windows: [
          {
            subscriptionId: 'sub-codex',
            windowKey: 'five_hour',
            usedPercent: 25,
            provenance: 'manual_clock',
            capturedAt: new Date(baseTime + 7_200_000 + 60_000).toISOString(),
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(p3.status).toBe(200);
    expect(p3.data.accepted).toBe(1);
    expect(p3.data.rejected).toBe(0);

    const finalPull = await jsonReq(app, 'GET', '/v1/sync/pull', undefined, reg.data.accessToken);
    expect(finalPull.data.windows[0].provenance).toBe('manual_clock');
    expect(finalPull.data.windows[0].usedPercent).toBe(25);
  });

  it('enforces full provenance ranking official_cli > official_api > browser_ext > manual_clock and subscription LWW', async () => {
    const { app } = boot();
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });
    const t0 = Date.parse('2026-12-19T14:00:00.000Z');

    // browser_ext beats manual_clock
    await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 10, provenance: 'manual_clock', capturedAt: new Date(t0).toISOString() }],
    }, reg.data.accessToken);

    const pExt = await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 20, provenance: 'browser_ext', capturedAt: new Date(t0 + 60_000).toISOString() }],
    }, reg.data.accessToken);
    expect(pExt.data.accepted).toBe(1);

    // official_api beats browser_ext
    const pApi = await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 30, provenance: 'official_api', capturedAt: new Date(t0 + 120_000).toISOString() }],
    }, reg.data.accessToken);
    expect(pApi.data.accepted).toBe(1);

    // browser_ext within 2h cannot beat official_api
    const pExtReject = await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 35, provenance: 'browser_ext', capturedAt: new Date(t0 + 180_000).toISOString() }],
    }, reg.data.accessToken);
    expect(pExtReject.data.rejected).toBe(1);

    // official_cli beats official_api
    const pCli = await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 40, provenance: 'official_cli', capturedAt: new Date(t0 + 240_000).toISOString() }],
    }, reg.data.accessToken);
    expect(pCli.data.accepted).toBe(1);

    // older official_cli rejected
    const pOldCli = await jsonReq(app, 'POST', '/v1/sync/push', {
      windows: [{ subscriptionId: 'sub-2', windowKey: 'weekly', usedPercent: 5, provenance: 'official_cli', capturedAt: new Date(t0 + 100_000).toISOString() }],
    }, reg.data.accessToken);
    expect(pOldCli.data.rejected).toBe(1);

    // Subscription LWW
    await jsonReq(app, 'POST', '/v1/sync/push', {
      subscriptions: [{ id: 'sub-2', providerId: 'codex', tierId: 'pro', updatedAt: '2026-12-19T14:10:00.000Z' }],
    }, reg.data.accessToken);
    const staleSub = await jsonReq(app, 'POST', '/v1/sync/push', {
      subscriptions: [{ id: 'sub-2', providerId: 'codex', tierId: 'plus', updatedAt: '2026-12-19T14:05:00.000Z' }],
    }, reg.data.accessToken);
    expect(staleSub.data.rejected).toBe(1);

    const pull = await jsonReq(app, 'GET', '/v1/sync/pull', undefined, reg.data.accessToken);
    expect(pull.data.windows[0].provenance).toBe('official_cli');
    expect(pull.data.windows[0].usedPercent).toBe(40);
    expect(pull.data.subscriptions[0].tierId).toBe('pro');

    const badSince = await jsonReq(app, 'GET', '/v1/sync/pull?since=not-a-date', undefined, reg.data.accessToken);
    expect(badSince.status).toBe(400);
  });

  it('persists auth and synced data across file-backed SQLite restarts', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'quotapulse-server-test-'));
    const dbPath = path.join(tmpDir, 'nested', 'state.sqlite');
    const secret = 'persistent-test-jwt-secret-key-32!';

    try {
      const inst1 = createApp({ dbPath, jwtSecret: secret });
      const reg = await jsonReq(inst1.app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });
      await jsonReq(
        inst1.app,
        'POST',
        '/v1/sync/push',
        {
          subscriptions: [{ id: 'sub-persist', providerId: 'claude', tierId: 'pro', updatedAt: '2026-12-19T15:00:00.000Z' }],
        },
        reg.data.accessToken,
      );
      inst1.close();

      const inst2 = createApp({ dbPath, jwtSecret: secret });
      instances.push(inst2);
      const pull = await jsonReq(inst2.app, 'GET', '/v1/sync/pull', undefined, reg.data.accessToken);
      expect(pull.status).toBe(200);
      expect(pull.data.subscriptions).toHaveLength(1);
      expect(pull.data.subscriptions[0].id).toBe('sub-persist');
    } finally {
      while (instances.length > 0) instances.pop()?.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

describe('Review Fixes (Multi-tenant History, Error Propagation, Strict AlertConfig)', () => {
  it('allows two different users to push usage_history rows with identical client-supplied id', async () => {
    const { app, db } = boot();
    const regA = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'A', platform: 'macos' });
    const regB = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'B', platform: 'ios' });

    const payload = {
      history: [
        {
          id: 'hist-1',
          subscriptionId: 'sub-1',
          windowKey: 'five_hour',
          usedPercent: 40,
          provenance: 'official_cli',
          capturedAt: '2026-12-19T16:00:00.000Z',
        },
      ],
    };

    const pushA = await jsonReq(app, 'POST', '/v1/sync/push', payload, regA.data.accessToken);
    const pushB = await jsonReq(app, 'POST', '/v1/sync/push', payload, regB.data.accessToken);
    expect(pushA.status).toBe(200);
    expect(pushA.data.accepted).toBe(1);
    expect(pushB.status).toBe(200);
    expect(pushB.data.accepted).toBe(1);

    const rows = db
      .prepare('SELECT user_id, id FROM usage_history WHERE id = ? ORDER BY user_id ASC')
      .all('hist-1') as Array<{ user_id: string; id: string }>;
    expect(rows).toHaveLength(2);
    expect(new Set(rows.map((r) => r.user_id))).toEqual(new Set([regA.data.userId, regB.data.userId]));
  });

  it('propagates DB and downstream errors after valid Bearer JWT as HTTP 500 instead of 401', async () => {
    const inst = boot();
    // Register route before first request so Hono SmartRouter includes it
    inst.app.get('/v1/test-boom', createBearerAuth(inst.db, inst.config), () => {
      throw new Error('downstream failure');
    });

    const reg = await jsonReq(inst.app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });

    // Downstream handler error after auth succeeds must return 500, not 401
    const downstreamRes = await jsonReq(inst.app, 'GET', '/v1/test-boom', undefined, reg.data.accessToken);
    expect(downstreamRes.status).toBe(500);

    // Close DB so the lookup inside createBearerAuth fails with a DB error, not a JWT error
    inst.close();
    const dbRes = await jsonReq(inst.app, 'GET', '/v1/devices', undefined, reg.data.accessToken);
    expect(dbRes.status).toBe(500);
  });

  it('enforces strict whitelisted alertConfig schema and rejects unknown keys with HTTP 400', async () => {
    const { app, db } = boot();
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Mac', platform: 'macos' });

    const invalid = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-bad-alert',
            providerId: 'claude',
            tierId: 'pro',
            alertConfig: { muted: false, unknownArbitraryField: 'injected' },
            updatedAt: '2026-12-19T16:00:00.000Z',
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(invalid.status).toBe(400);
    const countAfterInvalid = (db.prepare('SELECT COUNT(*) as c FROM subscriptions').get() as { c: number }).c;
    expect(countAfterInvalid).toBe(0);

    const validAlertConfig = {
      resetSoonMinutes: 15,
      antiWasteMinutes: 45,
      antiWasteMinRemainingPercent: 30,
      thresholdWarningPercent: 75,
      thresholdCriticalPercent: 90,
      muted: false,
      enableResetRecovery: true,
      enableAntiWaste: true,
      quietHours: { startHour: 23, endHour: 7, timezone: 'Asia/Shanghai' },
    };
    const valid = await jsonReq(
      app,
      'POST',
      '/v1/sync/push',
      {
        subscriptions: [
          {
            id: 'sub-good-alert',
            providerId: 'claude',
            tierId: 'pro',
            alertConfig: validAlertConfig,
            updatedAt: '2026-12-19T16:00:00.000Z',
          },
        ],
      },
      reg.data.accessToken,
    );
    expect(valid.status).toBe(200);
    expect(valid.data.accepted).toBe(1);

    const pull = await jsonReq(app, 'GET', '/v1/sync/pull', undefined, reg.data.accessToken);
    expect(pull.data.subscriptions[0].alertConfig).toEqual(validAlertConfig);
  });

  it('treats empty/whitespace JWT_SECRET as unset, generates 64-hex random secret, and throws in production', () => {
    const prevSecret = process.env.JWT_SECRET;
    const prevNodeEnv = process.env.NODE_ENV;
    try {
      process.env.JWT_SECRET = '';
      process.env.NODE_ENV = 'test';
      const cfgEmpty = resolveConfig({});
      expect(cfgEmpty.jwtSecret).toMatch(/^[0-9a-f]{64}$/);
      expect(cfgEmpty.jwtSecret).not.toBe('');

      process.env.JWT_SECRET = '   ';
      const cfgSpaces = resolveConfig({});
      expect(cfgSpaces.jwtSecret).toMatch(/^[0-9a-f]{64}$/);

      process.env.NODE_ENV = 'production';
      process.env.JWT_SECRET = '';
      expect(() => resolveConfig({})).toThrow(/JWT_SECRET/);

      const explicitProd = resolveConfig({ jwtSecret: 'explicit-prod-secret' });
      expect(explicitProd.jwtSecret).toBe('explicit-prod-secret');
    } finally {
      if (prevSecret === undefined) delete process.env.JWT_SECRET;
      else process.env.JWT_SECRET = prevSecret;
      if (prevNodeEnv === undefined) delete process.env.NODE_ENV;
      else process.env.NODE_ENV = prevNodeEnv;
    }
  });

  it('throttles POST /v1/auth/pair with HTTP 429 and Retry-After after 5 failed attempts per IP', async () => {
    let clock = Date.parse('2026-12-19T17:00:00.000Z');
    const { app } = boot({ now: () => clock });
    const reg = await jsonReq(app, 'POST', '/v1/auth/register', { deviceName: 'Desktop', platform: 'macos' });
    const codeRes = await jsonReq(app, 'POST', '/v1/auth/pairing-code', {}, reg.data.accessToken);
    const validCode = codeRes.data.code as string;
    const wrongCode = validCode === '000000' ? '999999' : '000000';

    const sendPair = (code: string, ip: string) =>
      app.request('/v1/auth/pair', {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'x-forwarded-for': ip,
        },
        body: JSON.stringify({ code, deviceName: 'Attacker', platform: 'ios' }),
      });

    for (let i = 0; i < 5; i++) {
      const res = await sendPair(wrongCode, '10.0.0.1');
      expect(res.status).toBe(401);
    }

    // 6th attempt from same IP is throttled with 429 + Retry-After
    const blocked = await sendPair(validCode, '10.0.0.1');
    expect(blocked.status).toBe(429);
    expect(Number(blocked.headers.get('retry-after'))).toBeGreaterThan(0);
    expect(await blocked.json()).toEqual({ error: 'Too many failed pairing attempts' });

    // Different IP is unaffected and can pair cleanly
    const otherIp = await sendPair(validCode, '10.0.0.2');
    expect(otherIp.status).toBe(201);

    // After sliding window expires (>5m), original IP is unblocked
    clock += 5 * 60 * 1000 + 1000;
    const codeRes2 = await jsonReq(app, 'POST', '/v1/auth/pairing-code', {}, reg.data.accessToken);
    const unblocked = await sendPair(codeRes2.data.code as string, '10.0.0.1');
    expect(unblocked.status).toBe(201);
  });
});
