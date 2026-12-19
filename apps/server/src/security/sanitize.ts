export const FORBIDDEN_KEY_PATTERN =
  /token|cookie|apikey|api_key|sessionkey|session_key|password|prompt|secret|authorization/i;

export class ForbiddenKeyError extends Error {
  readonly status = 400;
  readonly code = 'FORBIDDEN_KEY';
  readonly key: string;
  readonly keyPath: string;

  constructor(key: string, keyPath: string) {
    super(`Forbidden sensitive key "${key}" detected at "${keyPath}"`);
    this.name = 'ForbiddenKeyError';
    this.key = key;
    this.keyPath = keyPath;
  }
}

function inspectNode(value: unknown, currentPath: string, seen: WeakSet<object>): void {
  if (value === null || typeof value !== 'object') {
    return;
  }
  if (seen.has(value)) {
    return;
  }
  seen.add(value);

  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) {
      inspectNode(value[i], `${currentPath}[${i}]`, seen);
    }
    return;
  }

  for (const key of Object.keys(value as Record<string, unknown>)) {
    const nextPath = currentPath ? `${currentPath}.${key}` : key;
    if (FORBIDDEN_KEY_PATTERN.test(key)) {
      throw new ForbiddenKeyError(key, nextPath);
    }
    inspectNode((value as Record<string, unknown>)[key], nextPath, seen);
  }
}

export function assertNoForbiddenKeys(payload: unknown): void {
  inspectNode(payload, '', new WeakSet<object>());
}
