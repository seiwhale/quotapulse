import crypto from 'node:crypto';

export interface JwtPayload {
  sub: string;
  deviceId: string;
  iat: number;
  exp: number;
}

export class JwtError extends Error {
  readonly status = 401;

  constructor(message: string) {
    super(message);
    this.name = 'JwtError';
  }
}

function base64UrlEncode(input: string | Buffer): string {
  return Buffer.from(input).toString('base64url');
}

function base64UrlDecodeJson<T>(segment: string): T {
  try {
    const raw = Buffer.from(segment, 'base64url').toString('utf8');
    return JSON.parse(raw) as T;
  } catch {
    throw new JwtError('Malformed JWT segment');
  }
}

function signHmac(data: string, secret: string): Buffer {
  return crypto.createHmac('sha256', secret).update(data).digest();
}

export function signJwt(
  claims: { sub: string; deviceId: string },
  secret: string,
  options?: { ttlSeconds?: number; nowMs?: number },
): string {
  const nowSec = Math.floor((options?.nowMs ?? Date.now()) / 1000);
  const ttl = options?.ttlSeconds ?? 30 * 24 * 3600;
  const header = base64UrlEncode(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload: JwtPayload = {
    sub: claims.sub,
    deviceId: claims.deviceId,
    iat: nowSec,
    exp: nowSec + ttl,
  };
  const body = base64UrlEncode(JSON.stringify(payload));
  const signingInput = `${header}.${body}`;
  const sig = base64UrlEncode(signHmac(signingInput, secret));
  return `${signingInput}.${sig}`;
}

export function verifyJwt(token: string, secret: string, nowMs: number = Date.now()): JwtPayload {
  const parts = token.split('.');
  if (parts.length !== 3) {
    throw new JwtError('Invalid JWT format');
  }

  const [headerSeg, payloadSeg, sigSeg] = parts;
  const header = base64UrlDecodeJson<{ alg?: string; typ?: string }>(headerSeg);
  if (header.alg !== 'HS256') {
    throw new JwtError('Unsupported JWT algorithm');
  }

  const expectedSig = signHmac(`${headerSeg}.${payloadSeg}`, secret);
  let actualSig: Buffer;
  try {
    actualSig = Buffer.from(sigSeg, 'base64url');
  } catch {
    throw new JwtError('Invalid JWT signature encoding');
  }

  if (actualSig.length !== expectedSig.length || !crypto.timingSafeEqual(actualSig, expectedSig)) {
    throw new JwtError('Invalid JWT signature');
  }

  const payload = base64UrlDecodeJson<Partial<JwtPayload>>(payloadSeg);
  if (
    typeof payload.sub !== 'string' ||
    typeof payload.deviceId !== 'string' ||
    typeof payload.exp !== 'number' ||
    typeof payload.iat !== 'number'
  ) {
    throw new JwtError('Invalid JWT claims');
  }

  const nowSec = Math.floor(nowMs / 1000);
  if (payload.exp <= nowSec) {
    throw new JwtError('JWT expired');
  }

  return payload as JwtPayload;
}
