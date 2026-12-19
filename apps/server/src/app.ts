import { Hono } from 'hono';
import { resolveConfig, type CreateAppOptions, type ServerConfig } from './config.js';
import { openDatabase, type ServerDatabase } from './db/database.js';
import { createAuthRoutes } from './routes/auth.js';
import { createSyncRoutes } from './routes/sync.js';
import { ForbiddenKeyError } from './security/sanitize.js';

export interface AppInstance {
  app: Hono;
  db: ServerDatabase;
  config: ServerConfig;
  close(): void;
}

export function createApp(opts?: CreateAppOptions): AppInstance {
  const config = resolveConfig(opts);
  const db = openDatabase(config.dbPath);
  const app = new Hono();

  app.onError((err, c) => {
    if (err instanceof ForbiddenKeyError) {
      return c.json({ error: err.message, code: err.code, key: err.key, path: err.keyPath }, 400);
    }
    return c.json({ error: 'Internal server error' }, 500);
  });

  app.get('/health', (c) => {
    return c.json({
      status: 'ok',
      serverTime: new Date(config.now()).toISOString(),
    });
  });

  app.route('/', createAuthRoutes(db, config));
  app.route('/', createSyncRoutes(db, config));

  let closed = false;
  return {
    app,
    db,
    config,
    close() {
      if (!closed) {
        closed = true;
        db.close();
      }
    },
  };
}
