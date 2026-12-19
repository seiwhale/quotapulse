import crypto from 'node:crypto';

export type RegistrationMode = 'open' | 'invite_only';

export interface ServerConfig {
  port: number;
  host: string;
  dbPath: string;
  jwtSecret: string;
  registrationMode: RegistrationMode;
  serverInviteCode?: string;
  pairingTtlMs: number;
  jwtTtlSeconds: number;
  alertEvaluateIntervalMs: number;
  alertTimeoutMs: number;
  fetchFn: typeof fetch;
  now: () => number;
}

export interface CreateAppOptions {
  dbPath?: string;
  jwtSecret?: string;
  registrationMode?: RegistrationMode;
  serverInviteCode?: string;
  pairingTtlMs?: number;
  jwtTtlSeconds?: number;
  alertEvaluateIntervalMs?: number;
  alertTimeoutMs?: number;
  fetchFn?: typeof fetch;
  now?: () => number;
}

export function resolveConfig(opts: CreateAppOptions = {}): ServerConfig {
  const envMode = process.env.REGISTRATION_MODE;
  const registrationMode: RegistrationMode =
    opts.registrationMode ?? (envMode === 'invite_only' ? 'invite_only' : 'open');

  const port = Number.parseInt(process.env.PORT ?? '8787', 10);
  const pairingTtlMs =
    opts.pairingTtlMs ?? Number.parseInt(process.env.PAIRING_TTL_MS ?? String(5 * 60 * 1000), 10);
  const jwtTtlSeconds =
    opts.jwtTtlSeconds ?? Number.parseInt(process.env.JWT_TTL_SECONDS ?? String(30 * 24 * 3600), 10);
  const rawEvalInterval =
    opts.alertEvaluateIntervalMs ??
    Number.parseInt(process.env.ALERT_EVALUATE_INTERVAL_MS ?? String(60 * 1000), 10);
  const rawAlertTimeout =
    opts.alertTimeoutMs ??
    Number.parseInt(process.env.ALERT_TIMEOUT_MS ?? String(10_000), 10);

  const explicitSecret = opts.jwtSecret?.trim();
  const envSecret = process.env.JWT_SECRET?.trim();
  let jwtSecret: string;
  if (explicitSecret) {
    jwtSecret = explicitSecret;
  } else if (envSecret) {
    jwtSecret = envSecret;
  } else {
    if (process.env.NODE_ENV === 'production') {
      throw new Error('JWT_SECRET must be set to a non-empty value when NODE_ENV=production');
    }
    jwtSecret = crypto.randomBytes(32).toString('hex');
    const isTestEnv = process.env.NODE_ENV === 'test' || Boolean(process.env.VITEST);
    if (!isTestEnv) {
      console.warn('[quotapulse] JWT_SECRET is unset or empty; generated an ephemeral random secret.');
    }
  }

  return {
    port: Number.isFinite(port) && port > 0 ? port : 8787,
    host: process.env.HOST ?? '0.0.0.0',
    dbPath: opts.dbPath ?? process.env.DB_PATH ?? './data/quotapulse.sqlite',
    jwtSecret,
    registrationMode,
    serverInviteCode: opts.serverInviteCode ?? process.env.SERVER_INVITE_CODE,
    pairingTtlMs: Number.isFinite(pairingTtlMs) && pairingTtlMs > 0 ? pairingTtlMs : 5 * 60 * 1000,
    jwtTtlSeconds: Number.isFinite(jwtTtlSeconds) && jwtTtlSeconds > 0 ? jwtTtlSeconds : 30 * 24 * 3600,
    alertEvaluateIntervalMs: Number.isFinite(rawEvalInterval) && rawEvalInterval >= 0 ? rawEvalInterval : 60 * 1000,
    alertTimeoutMs: Number.isFinite(rawAlertTimeout) && rawAlertTimeout > 0 ? rawAlertTimeout : 10_000,
    fetchFn: opts.fetchFn ?? globalThis.fetch,
    now: opts.now ?? (() => Date.now()),
  };
}
