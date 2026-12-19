import { Hono } from 'hono';
import { resolveConfig, type CreateAppOptions, type ServerConfig } from './config.js';
import { openDatabase, type ServerDatabase } from './db/database.js';
import { createAlertRoutes } from './routes/alerts.js';
import { createAuthRoutes } from './routes/auth.js';
import { createBoardRoutes } from './routes/board.js';
import { createSyncRoutes } from './routes/sync.js';
import { createTeamRoutes } from './routes/teams.js';
import { ForbiddenKeyError } from './security/sanitize.js';
import { AlertDispatcher } from './services/alert-dispatcher.js';

export interface AppInstance {
  app: Hono;
  db: ServerDatabase;
  config: ServerConfig;
  alertDispatcher: AlertDispatcher;
  close(): void;
}

export function createApp(opts?: CreateAppOptions): AppInstance {
  const config = resolveConfig(opts);
  const db = openDatabase(config.dbPath);
  const app = new Hono();
  const alertDispatcher = new AlertDispatcher(db, {
    now: config.now,
    fetchFn: config.fetchFn,
    timeoutMs: config.alertTimeoutMs,
  });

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
  app.route('/', createTeamRoutes(db, config));
  app.route('/', createAlertRoutes(db, config, alertDispatcher));
  app.route('/', createBoardRoutes(db));

  let closed = false;
  let evaluating = false;
  let timer: ReturnType<typeof setInterval> | null = null;
  if (config.alertEvaluateIntervalMs > 0) {
    timer = setInterval(() => {
      if (closed || evaluating) return;
      evaluating = true;
      void alertDispatcher
        .evaluateAll()
        .catch(() => {
          // Swallow background alert evaluator errors so the timer loop stays resilient
        })
        .finally(() => {
          evaluating = false;
        });
    }, config.alertEvaluateIntervalMs);
    timer.unref?.();
  }

  return {
    app,
    db,
    config,
    alertDispatcher,
    close() {
      if (!closed) {
        closed = true;
        if (timer !== null) {
          clearInterval(timer);
          timer = null;
        }
        db.close();
      }
    },
  };
}
