import crypto from 'node:crypto';
import { Hono, type MiddlewareHandler } from 'hono';
import { z } from 'zod';
import type { ServerConfig } from '../config.js';
import { runInTransaction, type ServerDatabase } from '../db/database.js';
import { signJwt, verifyJwt } from '../security/jwt.js';

export interface AuthContext {
  userId: string;
  deviceId: string;
}

export type AuthEnv = {
  Variables: {
    auth: AuthContext;
  };
};

function sha256Hex(value: string): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

function timingSafeStringEqual(a: string, b: string): boolean {
  const hashA = crypto.createHash('sha256').update(a).digest();
  const hashB = crypto.createHash('sha256').update(b).digest();
  return crypto.timingSafeEqual(hashA, hashB);
}

const RegisterSchema = z.object({
  deviceName: z.string().trim().min(1).max(120).optional().default('Primary Device'),
  platform: z.string().trim().min(1).max(40).optional().default('unknown'),
  inviteCode: z.string().optional(),
});

const PairSchema = z.object({
  code: z.string().trim().regex(/^\d{6}$/, 'Pairing code must be a 6-digit number'),
  deviceName: z.string().trim().min(1).max(120),
  platform: z.string().trim().min(1).max(40),
});

export function createBearerAuth(db: ServerDatabase, config: ServerConfig): MiddlewareHandler<AuthEnv> {
  const findDeviceStmt = db.prepare('SELECT id, user_id FROM devices WHERE id = ? AND user_id = ?');
  const touchDeviceStmt = db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?');

  return async (c, next) => {
    const authHeader = c.req.header('authorization');
    if (!authHeader || !/^Bearer\s+/i.test(authHeader)) {
      return c.json({ error: 'Missing or invalid Authorization header' }, 401);
    }

    const token = authHeader.replace(/^Bearer\s+/i, '').trim();
    if (!token) {
      return c.json({ error: 'Missing bearer token' }, 401);
    }

    const nowMs = config.now();
    let claims;
    try {
      claims = verifyJwt(token, config.jwtSecret, nowMs);
    } catch {
      return c.json({ error: 'Invalid or expired access token' }, 401);
    }

    const device = findDeviceStmt.get(claims.deviceId, claims.sub) as { id: string; user_id: string } | undefined;
    if (!device) {
      return c.json({ error: 'Device not registered' }, 401);
    }

    touchDeviceStmt.run(new Date(nowMs).toISOString(), device.id);
    c.set('auth', { userId: claims.sub, deviceId: claims.deviceId });
    await next();
  };
}

async function readOptionalJson(req: { text(): Promise<string> }): Promise<{ ok: true; data: unknown } | { ok: false }> {
  const text = await req.text();
  if (!text.trim()) return { ok: true, data: {} };
  try {
    return { ok: true, data: JSON.parse(text) };
  } catch {
    return { ok: false };
  }
}

const PAIR_MAX_FAILED_ATTEMPTS = 5;
const PAIR_WINDOW_MS = 5 * 60 * 1000;

function resolveClientIp(req: { header(name: string): string | undefined }): string {
  const xff = req.header('x-forwarded-for');
  if (xff) {
    const first = xff.split(',')[0]?.trim();
    if (first) return first;
  }
  const realIp = req.header('x-real-ip')?.trim();
  if (realIp) return realIp;
  return 'local';
}

export function createAuthRoutes(db: ServerDatabase, config: ServerConfig): Hono<AuthEnv> {
  const router = new Hono<AuthEnv>();
  const requireAuth = createBearerAuth(db, config);
  const failedPairAttempts = new Map<string, number[]>();

  function getRecentPairFailures(ip: string, nowMs: number): number[] {
    const cutoff = nowMs - PAIR_WINDOW_MS;
    const existing = failedPairAttempts.get(ip);
    if (!existing) return [];
    const recent = existing.filter((ts) => ts > cutoff);
    if (recent.length === 0) {
      failedPairAttempts.delete(ip);
    } else if (recent.length !== existing.length) {
      failedPairAttempts.set(ip, recent);
    }
    return recent;
  }

  function recordPairFailure(ip: string, nowMs: number): void {
    const recent = getRecentPairFailures(ip, nowMs);
    recent.push(nowMs);
    failedPairAttempts.set(ip, recent);
  }

  const insertUserStmt = db.prepare('INSERT INTO users (id, recovery_key_hash, created_at) VALUES (?, ?, ?)');
  const insertDeviceStmt = db.prepare(
    'INSERT INTO devices (id, user_id, device_name, platform, created_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?)',
  );
  const pruneCodesStmt = db.prepare('DELETE FROM pairing_codes WHERE expires_at <= ?');
  const insertCodeStmt = db.prepare(
    'INSERT INTO pairing_codes (code_hash, user_id, created_by_device_id, expires_at, used_at, created_at) VALUES (?, ?, ?, ?, NULL, ?)',
  );
  const findCodeStmt = db.prepare(
    'SELECT code_hash, user_id, expires_at, used_at FROM pairing_codes WHERE code_hash = ?',
  );
  const consumeCodeStmt = db.prepare(
    'UPDATE pairing_codes SET used_at = ? WHERE code_hash = ? AND used_at IS NULL AND expires_at > ?',
  );
  const listDevicesStmt = db.prepare(
    'SELECT id, device_name, platform, created_at, last_seen_at FROM devices WHERE user_id = ? ORDER BY created_at ASC',
  );

  router.post('/v1/auth/register', async (c) => {
    const raw = await readOptionalJson(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);

    const parsed = RegisterSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    if (config.registrationMode === 'invite_only') {
      const expected = config.serverInviteCode;
      const provided = parsed.data.inviteCode;
      if (!expected || !provided || !timingSafeStringEqual(provided, expected)) {
        return c.json({ error: 'Valid inviteCode is required in invite_only mode' }, 403);
      }
    }

    const nowMs = config.now();
    const nowIso = new Date(nowMs).toISOString();
    const userId = crypto.randomUUID();
    const deviceId = crypto.randomUUID();
    const recoveryKey = `qp_rk_${crypto.randomBytes(24).toString('base64url')}`;

    runInTransaction(db, () => {
      insertUserStmt.run(userId, sha256Hex(recoveryKey), nowIso);
      insertDeviceStmt.run(deviceId, userId, parsed.data.deviceName, parsed.data.platform, nowIso, nowIso);
    });

    const accessToken = signJwt({ sub: userId, deviceId }, config.jwtSecret, {
      ttlSeconds: config.jwtTtlSeconds,
      nowMs,
    });

    return c.json({ userId, deviceId, accessToken, recoveryKey }, 201);
  });

  router.post('/v1/auth/pairing-code', requireAuth, (c) => {
    const { userId, deviceId } = c.get('auth');
    const nowMs = config.now();
    const nowIso = new Date(nowMs).toISOString();
    const expiresAt = new Date(nowMs + config.pairingTtlMs).toISOString();

    pruneCodesStmt.run(nowIso);

    let code = '';
    let inserted = false;
    for (let attempt = 0; attempt < 5; attempt++) {
      code = crypto.randomInt(0, 1_000_000).toString().padStart(6, '0');
      try {
        insertCodeStmt.run(sha256Hex(code), userId, deviceId, expiresAt, nowIso);
        inserted = true;
        break;
      } catch {
        // Retry on rare 6-digit hash collision
      }
    }

    if (!inserted) {
      return c.json({ error: 'Unable to allocate pairing code' }, 500);
    }
    return c.json({ code, expiresAt }, 201);
  });

  router.post('/v1/auth/pair', async (c) => {
    const nowMs = config.now();
    const clientIp = resolveClientIp(c.req);
    const recentFailures = getRecentPairFailures(clientIp, nowMs);
    if (recentFailures.length >= PAIR_MAX_FAILED_ATTEMPTS) {
      const retryAfterSeconds = Math.max(
        1,
        Math.ceil((recentFailures[0] + PAIR_WINDOW_MS - nowMs) / 1000),
      );
      c.header('Retry-After', String(retryAfterSeconds));
      return c.json({ error: 'Too many failed pairing attempts' }, 429);
    }

    const raw = await readOptionalJson(c.req);
    if (!raw.ok) return c.json({ error: 'Invalid JSON body' }, 400);

    const parsed = PairSchema.safeParse(raw.data);
    if (!parsed.success) {
      return c.json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const nowIso = new Date(nowMs).toISOString();
    const codeHash = sha256Hex(parsed.data.code);

    const existing = findCodeStmt.get(codeHash) as
      | { code_hash: string; user_id: string; expires_at: string; used_at: string | null }
      | undefined;

    if (!existing || existing.used_at !== null || existing.expires_at <= nowIso) {
      recordPairFailure(clientIp, nowMs);
      return c.json({ error: 'Invalid or expired pairing code' }, 401);
    }

    const deviceId = crypto.randomUUID();
    const consumed = runInTransaction(db, () => {
      const result = consumeCodeStmt.run(nowIso, codeHash, nowIso);
      if (result.changes !== 1) return false;
      insertDeviceStmt.run(deviceId, existing.user_id, parsed.data.deviceName, parsed.data.platform, nowIso, nowIso);
      return true;
    });

    if (!consumed) {
      recordPairFailure(clientIp, nowMs);
      return c.json({ error: 'Invalid or expired pairing code' }, 401);
    }

    failedPairAttempts.delete(clientIp);
    const accessToken = signJwt({ sub: existing.user_id, deviceId }, config.jwtSecret, {
      ttlSeconds: config.jwtTtlSeconds,
      nowMs,
    });

    return c.json({ userId: existing.user_id, deviceId, accessToken }, 201);
  });

  router.get('/v1/devices', requireAuth, (c) => {
    const { userId } = c.get('auth');
    const rows = listDevicesStmt.all(userId) as Array<{
      id: string;
      device_name: string;
      platform: string;
      created_at: string;
      last_seen_at: string;
    }>;

    return c.json({
      devices: rows.map((row) => ({
        id: row.id,
        deviceName: row.device_name,
        platform: row.platform,
        createdAt: row.created_at,
        lastSeenAt: row.last_seen_at,
      })),
    });
  });

  return router;
}
