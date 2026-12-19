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

  return {
    port: Number.isFinite(port) && port > 0 ? port : 8787,
    host: process.env.HOST ?? '0.0.0.0',
    dbPath: opts.dbPath ?? process.env.DB_PATH ?? './data/quotapulse.sqlite',
    jwtSecret: opts.jwtSecret ?? process.env.JWT_SECRET ?? crypto.randomBytes(32).toString('hex'),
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
