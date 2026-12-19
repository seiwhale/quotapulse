#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SMOKE_TMP_DIR=""
SMOKE_SERVER_PID=""
MODE="all"
for arg in "$@"; do
  case "$arg" in
    --node-only) MODE="node" ;;
    --flutter-only) MODE="flutter" ;;
    *)
      echo "Unknown argument: $arg (expected --node-only or --flutter-only)" >&2
      exit 2
      ;;
  esac
done

cleanup_smoke() {
  local status=$?
  if [[ -n "$SMOKE_SERVER_PID" ]] && kill -0 "$SMOKE_SERVER_PID" 2>/dev/null; then
    kill "$SMOKE_SERVER_PID" 2>/dev/null || true
    wait "$SMOKE_SERVER_PID" 2>/dev/null || true
  fi
  SMOKE_SERVER_PID=""
  if [[ "$status" -ne 0 ]] && [[ -n "$SMOKE_TMP_DIR" ]] && [[ -f "$SMOKE_TMP_DIR/server.log" ]]; then
    echo "--- Smoke server log ($SMOKE_TMP_DIR/server.log) ---" >&2
    cat "$SMOKE_TMP_DIR/server.log" >&2 || true
  fi
  if [[ -n "$SMOKE_TMP_DIR" ]]; then
    rm -rf "$SMOKE_TMP_DIR"
    SMOKE_TMP_DIR=""
  fi
}
trap cleanup_smoke EXIT INT TERM

log_step() {
  printf "\n==> %s\n" "$1"
}

resolve_node() {
  if [[ -n "${NODE_BIN:-}" ]] && [[ -x "$NODE_BIN" ]]; then
    export PATH="$(dirname "$NODE_BIN"):$PATH"
    return 0
  fi
  if command -v node >/dev/null 2>&1; then
    local major
    major="$(node -p 'Number(process.versions.node.split(".")[0])')"
    if [[ "$major" -ge 22 ]]; then
      return 0
    fi
  fi
  local nvm_root="${NVM_DIR:-$HOME/.nvm}"
  local candidate=""
  local best=""
  for candidate in "$nvm_root"/versions/node/v22.*/bin/node; do
    if [[ -x "$candidate" ]]; then
      best="$candidate"
    fi
  done
  if [[ -n "$best" ]]; then
    export PATH="$(dirname "$best"):$PATH"
    return 0
  fi
  echo "ERROR: Node.js >= 22 is required (set NODE_BIN or install via nvm)." >&2
  exit 1
}

resolve_flutter() {
  if [[ -n "${FLUTTER_BIN:-}" ]] && [[ -x "$FLUTTER_BIN" ]]; then
    return 0
  fi
  if command -v flutter >/dev/null 2>&1; then
    FLUTTER_BIN="$(command -v flutter)"
    return 0
  fi
  local candidate
  for candidate in "$HOME/.flutter/bin/flutter" "$HOME/flutter/bin/flutter"; do
    if [[ -x "$candidate" ]]; then
      FLUTTER_BIN="$candidate"
      return 0
    fi
  done
  echo "ERROR: Flutter SDK is required (set FLUTTER_BIN or add flutter to PATH)." >&2
  exit 1
}

run_node_checks() {
  resolve_node
  echo "Using Node: $(command -v node) ($(node -v))"

  log_step "1/6 Catalog validation & unit tests"
  node "$ROOT_DIR/packages/catalog/validate.mjs"
  node --test "$ROOT_DIR/packages/catalog/catalog.test.mjs"

  log_step "2/6 Catalog parity check (packages/catalog vs apps/client/assets/catalog)"
  diff -u \
    "$ROOT_DIR/packages/catalog/providers.json" \
    "$ROOT_DIR/apps/client/assets/catalog/providers.json"
  echo "Catalog parity OK."

  log_step "3/6 Browser extension syntax check & parser tests"
  while IFS= read -r jsfile; do
    node --check "$jsfile"
  done < <(find "$ROOT_DIR/apps/extension/src" -type f \( -name '*.js' -o -name '*.mjs' \) | sort)
  node --test "$ROOT_DIR/apps/extension/test/parsers.test.mjs"

  log_step "4/6 Server typecheck, build & test suite"
  npm --prefix "$ROOT_DIR/apps/server" run typecheck
  npm --prefix "$ROOT_DIR/apps/server" run build
  npm --prefix "$ROOT_DIR/apps/server" test

  log_step "5/6 Live E2E HTTP smoke test against compiled apps/server/dist/index.js"
  run_live_smoke
}

run_live_smoke() {
  local smoke_port
  SMOKE_TMP_DIR="$(mktemp -d)"
  SMOKE_SERVER_PID=""

  smoke_port="$(node -e '
    const net = require("node:net");
    const s = net.createServer();
    s.listen(0, "127.0.0.1", () => {
      console.log(s.address().port);
      s.close();
    });
  ')"

  HOST="127.0.0.1" \
  PORT="$smoke_port" \
  DB_PATH="$SMOKE_TMP_DIR/smoke.sqlite" \
  JWT_SECRET="quotapulse-smoke-secret-key" \
  ALERT_EVALUATE_INTERVAL_MS="0" \
    node --no-warnings=ExperimentalWarning "$ROOT_DIR/apps/server/dist/index.js" \
    >"$SMOKE_TMP_DIR/server.log" 2>&1 &
  SMOKE_SERVER_PID=$!

  SMOKE_BASE_URL="http://127.0.0.1:${smoke_port}" node --input-type=module - <<'EOF'
const base = process.env.SMOKE_BASE_URL;
const assert = (cond, msg) => { if (!cond) throw new Error(`Smoke assertion failed: ${msg}`); };

let healthy = false;
for (let i = 0; i < 40; i++) {
  try {
    const r = await fetch(`${base}/health`);
    if (r.status === 200) {
      const body = await r.json();
      assert(body.status === 'ok', 'GET /health body.status !== ok');
      healthy = true;
      break;
    }
  } catch {}
  await new Promise((r) => setTimeout(r, 100));
}
assert(healthy, 'Server did not become healthy on /health');
console.log('  [OK] GET /health -> 200');

const regRes = await fetch(`${base}/v1/auth/register`, {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ deviceName: 'Smoke Runner', platform: 'ci' }),
});
assert(regRes.status === 201, `POST /v1/auth/register expected 201, got ${regRes.status}`);
const reg = await regRes.json();
assert(typeof reg.accessToken === 'string' && reg.accessToken.length > 10, 'missing accessToken');
console.log('  [OK] POST /v1/auth/register -> 201');

const authHeaders = {
  'content-type': 'application/json',
  authorization: `Bearer ${reg.accessToken}`,
};
const nowIso = new Date().toISOString();
const resetsIso = new Date(Date.now() + 3 * 3600 * 1000).toISOString();

const pushRes = await fetch(`${base}/v1/sync/push`, {
  method: 'POST',
  headers: authHeaders,
  body: JSON.stringify({
    subscriptions: [{
      id: 'sub-smoke-claude',
      providerId: 'claude',
      tierId: 'pro',
      monthlyPrice: 20,
      currency: 'USD',
      sourceMode: 'auto_desktop',
      updatedAt: nowIso,
    }],
    windows: [{
      subscriptionId: 'sub-smoke-claude',
      windowKey: 'five_hour',
      windowType: 'rolling_from_first_use',
      usedPercent: 42.5,
      resetsAt: resetsIso,
      provenance: 'official_cli',
      capturedAt: nowIso,
    }],
  }),
});
assert(pushRes.status === 200, `POST /v1/sync/push expected 200, got ${pushRes.status}`);
console.log('  [OK] POST /v1/sync/push (sanitized window) -> 200');

const badPushRes = await fetch(`${base}/v1/sync/push`, {
  method: 'POST',
  headers: authHeaders,
  body: JSON.stringify({ subscriptions: [], windows: [], sessionKey: 'sk-forbidden-secret' }),
});
assert(badPushRes.status === 400, `POST /v1/sync/push with sessionKey expected 400, got ${badPushRes.status}`);
const badPushJson = await badPushRes.json();
assert(badPushJson.code === 'FORBIDDEN_KEY', `expected error code FORBIDDEN_KEY, got ${badPushJson.code}`);
console.log('  [OK] POST /v1/sync/push (forbidden sessionKey rejected with FORBIDDEN_KEY) -> 400');

const teamRes = await fetch(`${base}/v1/teams`, {
  method: 'POST',
  headers: authHeaders,
  body: JSON.stringify({ name: 'Smoke Team', displayName: 'Smoke Admin', monthlyBudgetUsd: 500 }),
});
assert(teamRes.status === 201, `POST /v1/teams expected 201, got ${teamRes.status}`);
const team = await teamRes.json();
assert(typeof team.readonlyToken === 'string' && team.readonlyToken.startsWith('qp_ro_'), 'missing readonlyToken');
console.log('  [OK] POST /v1/teams -> 201');

const boardRes = await fetch(`${base}/team-board`);
assert(boardRes.status === 200, `GET /team-board expected 200, got ${boardRes.status}`);
const boardHtml = await boardRes.text();
assert(boardHtml.includes('QuotaPulse'), 'GET /team-board HTML missing QuotaPulse title');
console.log('  [OK] GET /team-board -> 200 (HTML)');

const summaryRes = await fetch(`${base}/v1/board/summary`, {
  headers: { 'x-board-token': team.readonlyToken },
});
assert(summaryRes.status === 200, `GET /v1/board/summary expected 200, got ${summaryRes.status}`);
const summary = await summaryRes.json();
assert(summary.workspace?.name === 'Smoke Team', 'GET /v1/board/summary workspace.name mismatch');
console.log('  [OK] GET /v1/board/summary (x-board-token) -> 200 (JSON)');
EOF

  cleanup_smoke
}

run_flutter_checks() {
  resolve_flutter
  echo "Using Flutter: $FLUTTER_BIN"

  log_step "6/6 Flutter analyze & test suite"
  (
    cd "$ROOT_DIR/apps/client"
    "$FLUTTER_BIN" --suppress-analytics analyze
    "$FLUTTER_BIN" --suppress-analytics test
  )
}

case "$MODE" in
  all)
    run_node_checks
    run_flutter_checks
    ;;
  node)
    run_node_checks
    ;;
  flutter)
    run_flutter_checks
    ;;
esac

printf "\nALL QUOTAPULSE VERIFICATION CHECKS PASSED (%s).\n" "$MODE"
