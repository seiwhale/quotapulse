import { serve } from '@hono/node-server';
import { createApp } from './app.js';

const { app, config, close } = createApp();

const server = serve(
  {
    fetch: app.fetch,
    port: config.port,
    hostname: config.host,
  },
  (info) => {
    console.log(`QuotaPulse server listening on http://${info.address}:${info.port}`);
  },
);

function shutdown() {
  server.close(() => {
    close();
    process.exit(0);
  });
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
