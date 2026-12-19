import fs from 'node:fs';
import { Hono } from 'hono';
import type { ServerDatabase } from '../db/database.js';
import { buildTeamSummary, sha256Hex, timingSafeHexEqual } from './teams.js';

const TEAM_BOARD_HTML_URL = new URL('../../public/team-board.html', import.meta.url);

export function createBoardRoutes(db: ServerDatabase): Hono {
  const router = new Hono();
  const findWorkspaceByTokenStmt = db.prepare(
    'SELECT id, readonly_token_hash FROM team_workspaces WHERE readonly_token_hash = ?',
  );

  let cachedHtml: string | null = null;
  function loadTeamBoardHtml(): string {
    if (cachedHtml === null) {
      cachedHtml = fs.readFileSync(TEAM_BOARD_HTML_URL, 'utf8');
    }
    return cachedHtml;
  }

  router.get('/team-board', (c) => {
    const html = loadTeamBoardHtml();
    c.header('Cache-Control', 'no-cache');
    return c.html(html, 200);
  });

  router.get('/v1/board/summary', (c) => {
    const rawToken = (c.req.query('token') ?? c.req.header('x-board-token') ?? '').trim();
    if (!rawToken) {
      return c.json({ error: 'Missing readonly token' }, 401);
    }

    const candidateHash = sha256Hex(rawToken);
    const row = findWorkspaceByTokenStmt.get(candidateHash) as
      | { id: string; readonly_token_hash: string }
      | undefined;

    if (!row || !timingSafeHexEqual(row.readonly_token_hash, candidateHash)) {
      return c.json({ error: 'Invalid or rotated readonly token' }, 401);
    }

    const summary = buildTeamSummary(db, row.id, { role: 'readonly' });
    if (!summary) {
      return c.json({ error: 'Workspace not found' }, 404);
    }

    c.header('Cache-Control', 'no-store');
    return c.json(summary);
  });

  return router;
}
