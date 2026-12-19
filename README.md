# QuotaPulse

**English** | [简体中文](./README.zh-CN.md)

**Cross-platform AI subscription quota countdown, pace radar, anti-waste reminders, and self-hosted team spend/quota board.**

QuotaPulse tracks rolling 5-hour caps, weekly fixed anchors, daily UTC resets, and monthly billing/rollover cycles across **13 major AI coding & agent subscriptions** — running natively on **macOS, Windows, iOS, and Android** from a single Flutter codebase, backed by an optional zero-dependency **Node 22 + built-in SQLite** self-hostable sync server and a passive **MV3 browser extension**.

## Why QuotaPulse?

- **Multi-window quota radar**: Handles `rolling_from_first_use` (5h Claude / Codex / Gemini), `fixed_weekly_anchor`, `daily_utc`, `monthly_calendar_first`, and `monthly_billing_day` (with Feb/Apr end-of-month clamping and `rolloverMonths` awareness).
- **Weighted pace prediction**: Estimates time-to-exhaustion (`underused`, `on_track`, `fast`, `critical`) once >= 2 snapshots span >= 15 minutes.
- **Smart alert suppression**: Automatically suppresses `anti_waste` reminders when credits roll over (`rolloverMonths > 0`), suppresses noisy alerts on stale windows (`isStale: true`), and respects midnight-crossing quiet hours.
- **Multi-source provenance merging**: Deterministic priority `official_cli > official_api > browser_ext > manual_clock` with a 2-hour staleness override window.
- **Self-hosted Team Web Board & Push**: Zero-credential read-only team dashboard (`/team-board`) plus `ntfy`, Slack, Discord, and generic webhook push alerts.

## Architecture

```text
+-----------------------------------------------------------------------+
|                       Local Devices (Zero Credentials)                |
|                                                                       |
|  +-----------------------+     +-----------------------------------+  |
|  | Official CLI / APIs   |     | Passive MV3 Browser Extension     |  |
|  | - Claude statusLine   |     | - User-granted optional hosts     |  |
|  | - Codex JSON-RPC      |     | - Parses visible DOM text only    |  |
|  | - Gemini/Antigravity  |     | - Zero chrome.cookies permission  |  |
|  | - GitHub/Admin APIs   |     +-----------------+-----------------+  |
|  +-----------+-----------+                       |                    |
|              |              POST 127.0.0.1       | (Bearer token)     |
|              v              /ingest/extension    v                    |
|  +-----------------------------------------------------------------+  |
|  |  Flutter Client (macOS / Windows / iOS / Android)               |  |
|  |  Radar | Timeline | Spend & Pace | Team | Settings              |  |
|  |  Local JSON Store + .ics Calendar Export + Widget Snapshot      |  |
|  +--------------------------------+--------------------------------+  |
+-----------------------------------|-----------------------------------+
                                    | HTTPS (Sanitized numeric metrics ONLY)
                                    | Never transmits cookies, tokens, or keys
                                    v
+-----------------------------------------------------------------------+
|             Self-Hosted Server (apps/server, Node 22 + SQLite)        |
|  - /v1/auth/*    Device registration, 6-digit pairing, HMAC JWT       |
|  - /v1/sync/*    Provenance-aware push/pull + strict key sanitizer    |
|  - /v1/teams/*   Seat sharing, org pool snapshots, budget rollups     |
|  - /v1/alerts/*  ntfy, Slack, Discord, Webhook alert dispatcher       |
|  - /team-board   Read-only HTML team dashboard (x-board-token)        |
+-----------------------------------------------------------------------+
```

## Supported Providers (13-Provider Catalog)

Defined in [`packages/catalog/providers.json`](./packages/catalog/providers.json) (schema v1.0.0) and bundled verbatim into the Flutter client:

| Provider | Category | Tiers | Reset Windows | Collection Sources |
| --- | --- | --- | --- | --- |
| **Claude / Claude Code** (`claude`) | Frontier | Free, Pro ($20), Max 5x ($100), Ultra 10x ($200, waives 5h), Team Std ($25), Team Prem ($125) | 5h rolling, weekly anchor | `official_cli`, `official_api`, `browser_ext`, `manual_clock` |
| **OpenAI ChatGPT / Codex** (`openai_codex`) | Frontier | Free, Go ($8), Plus ($20), Pro ($200), Business ($25) | 5h rolling, weekly anchor | `official_cli`, `official_api`, `browser_ext`, `manual_clock` |
| **Google Gemini / Antigravity / Jules** (`google_gemini`) | Frontier | Free, AI Plus ($4.99), AI Pro ($19.99), AI Ultra 5x ($99.99), AI Ultra 20x ($199.99) | 5h rolling, weekly anchor, daily UTC, Jules rolling | `official_cli`, `browser_ext`, `manual_clock` |
| **Grok Build / Cursor** (`grok_build`) | Coding IDE | X Sub Plus ($8) / Prem ($30) / Super ($100) / Ultra ($200), Legacy Cursor Pro ($20) / Pro+ ($60) / Ultra ($200) | weekly anchor, monthly billing day | `official_api`, `browser_ext`, `manual_clock` |
| **GitHub Copilot** (`github_copilot`) | Coding IDE | Free, Pro ($10), Pro+ ($39), Max ($100), Business ($19), Enterprise ($39) | monthly 1st UTC, monthly billing day | `official_api`, `manual_clock` |
| **Devin & Devin Desktop** (`devin`) | Coding IDE | Free, Pro ($20), Max ($200), Teams ($80), Enterprise | weekly anchor, daily UTC, monthly ACU | `browser_ext`, `manual_clock` |
| **AWS Kiro** (`aws_kiro`) | Coding IDE | Free, Pro ($20), Pro+ ($40), Pro Max ($100), Power ($200) | monthly 1st UTC | `manual_clock` |
| **Manus** (`manus`) | General Agent | Free, Pro 20 ($20), Pro 40 ($40), Team ($20) | daily UTC, monthly billing day | `browser_ext`, `manual_clock` |
| **Lovable** (`lovable`) | General Agent | Free, Pro ($25), Business ($50) | daily UTC, weekly sim, monthly (1-mo rollover) | `browser_ext`, `manual_clock` |
| **Replit Agent** (`replit`) | General Agent | Core ($20), Pro ($40) | monthly billing day (rollover) | `browser_ext`, `manual_clock` |
| **Augment Code** (`augment_code`) | Coding IDE | Standard ($20), Business ($100) | monthly billing day | `manual_clock` |
| **Factory** (`factory`) | Coding IDE | Free BYOK, Pro ($20), Plus 5x ($100), Max 10x ($200) | monthly billing day | `manual_clock` |
| **Amp** (`amp`) | Coding IDE | Hobby PAYG, Megawatt 20 ($20), Megawatt 50 ($50), Gigawatt ($200) | daily UTC, monthly billing day | `manual_clock` |

## Zero-Credential & Compliance Guarantees

QuotaPulse is engineered from the ground up to respect provider Terms of Service and keep secrets strictly local:

1. **No cookie scraping or session hijacking**: The MV3 extension does **not** declare `chrome.cookies` or `webRequest`, only requests per-site `optional_host_permissions` when toggled by the user, and passively parses visible usage text on open tabs.
2. **Loopback-only extension ingestion**: Extension snapshots are sent exclusively to `http://127.0.0.1:<port>/ingest/extension` with a local Bearer token.
3. **Hard-blocked credential transmission (client + server)**: Both `apps/client` and `apps/server` recursively inspect sync payloads and reject forbidden credential keys (`cookie`, `sessionKey`, `accessToken`, `refreshToken`, `apiKey`, `authorization`, etc.) with HTTP `400 FORBIDDEN_KEY`.
4. **Official API keys stay on-device**: Optional GitHub PATs or Org Admin keys are sent only to official provider billing endpoints and are never persisted or forwarded to the QuotaPulse sync server.
5. **Hashed server secrets**: Recovery keys, 6-digit pairing codes, team invite codes, and read-only board tokens are stored strictly as SHA-256 hashes and verified with constant-time comparisons.

## Quick Start

### 1. Flutter Client (macOS / Windows / iOS / Android)

Requires Flutter stable (`>= 3.3.0` Dart SDK).

```bash
cd apps/client
flutter --suppress-analytics pub get
flutter --suppress-analytics run -d macos      # or windows / ios / android
```

### 2. Self-Hosted Server with Docker Compose (`ntfy` + Team Web Board)

```bash
cp .env.example .env
# Generate and paste a strong JWT_SECRET into .env:
openssl rand -hex 32

# Start QuotaPulse sync & team server on http://127.0.0.1:8787
docker compose up -d

# Optional: also start a self-hosted ntfy push relay on http://127.0.0.1:8090
docker compose --profile ntfy up -d

# Verify health
curl http://127.0.0.1:8787/health
```

**Team Web Board**: After creating a team workspace (`POST /v1/teams` or from the Flutter **Team** tab), copy the generated read-only token (`qp_ro_...`) and open:

```text
http://<your-server>:8787/team-board
```

Paste the read-only token (sent via the `x-board-token` header to `GET /v1/board/summary`) to view live seat quota utilization, org API pool spend, and monthly budget progress without exposing member credentials.

**Push Alerts & Team Webhooks**:
- **Personal push channels** (`ntfy`, `gotify`, `webhook`, `fcm`, `apns`): Configure via `PUT /v1/alerts/channels` (or the **Settings** tab) pointing to `https://ntfy.sh/<your-topic>` or your self-hosted `http://ntfy/quotapulse` relay.
- **Team webhooks** (`slack`, `feishu`, `dingtalk`, `discord`, `generic`): Register per-workspace webhooks via `POST /v1/teams/:workspaceId/webhooks`.

### 3. MV3 Browser Extension (Chrome / Edge / Brave Sideloading)

1. Open `chrome://extensions` and enable **Developer mode**.
2. Click **Load unpacked** and select `apps/extension/`.
3. Open the QuotaPulse popup, paste your local loopback port & Bearer token from the Flutter desktop app's **Settings** tab, and toggle only the usage sites you want to enable.
4. Visit any enabled usage page (e.g., `claude.ai/settings/usage`, `chatgpt.com/codex/settings/usage`) to passively push a sanitized snapshot to `127.0.0.1`.

### 4. End-to-End Local Verification

```bash
bash scripts/verify-all.sh
```

Runs catalog schema validation & parity checks, MV3 extension syntax & parser tests, server TypeScript typecheck/build/Vitest suite, a live HTTP E2E smoke test against the compiled server, and Flutter analyze + unit/widget tests.

## Documentation & Research

- [Design Specification](./docs/specs/2026-12-19-quotapulse-design.md)
- [Research 01: AI Agent Products & Quota Reset Mechanics](./docs/research/01-agent-products-and-resets.md)
- [Research 02: Compliant Technical Collection Feasibility](./docs/research/02-technical-collection-feasibility.md)
- [Research 03: Competitor Landscape & Differentiation](./docs/research/03-competitor-landscape.md)
- [Contributing Guide](./CONTRIBUTING.md)

## License

MIT — see [LICENSE](./LICENSE).
