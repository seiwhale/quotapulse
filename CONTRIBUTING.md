# Contributing to QuotaPulse

Thank you for contributing to QuotaPulse! This guide covers local setup, adding new AI providers to the catalog, running full end-to-end verification, and our PR review checklist.

## Prerequisites

- **Node.js >= 22.0.0** (uses built-in `node:sqlite`, `node:test`, and native `fetch`)
- **Flutter stable** (Dart SDK `>= 3.3.0`)
- **Docker** (optional, for testing `docker compose up`)

## Repository Layout

```text
packages/catalog/          # Source-of-truth 13-provider catalog, JSON Schema, validator & tests
apps/server/               # Node 22 + Hono + built-in SQLite sync, team, alert & web board server
apps/client/               # Cross-platform Flutter app (macOS, Windows, iOS, Android)
apps/extension/            # Passive MV3 browser extension (loopback-only ingestion)
scripts/verify-all.sh      # Full 6-stage local & CI verification runner
docs/research/             # Product reset rules, collection feasibility, competitor analysis
docs/specs/                # Architecture & API design specification
```

## Development Setup

```bash
# 1. Install server dependencies
npm --prefix apps/server ci

# 2. Install Flutter client dependencies
(cd apps/client && flutter --suppress-analytics pub get)

# 3. Run the full verification suite before making changes
bash scripts/verify-all.sh
```

To run individual packages during iteration:

- **Catalog**: `node packages/catalog/validate.mjs && node --test packages/catalog/catalog.test.mjs`
- **Extension**: `node --test apps/extension/test/parsers.test.mjs`
- **Server**: `npm --prefix apps/server run dev` (or `typecheck`, `build`, `test`)
- **Flutter client**: `cd apps/client && flutter --suppress-analytics analyze && flutter --suppress-analytics test`

## Adding or Updating an AI Provider

1. Edit `packages/catalog/providers.json` following `packages/catalog/schema.json`:
   - `resetDayOfWeek` uses JavaScript numbering (`0 = Sunday` through `6 = Saturday`).
   - Use only supported `windowType` values: `rolling_from_first_use`, `fixed_weekly_anchor`, `daily_utc`, `monthly_calendar_first`, `monthly_billing_day`.
   - Set `rolloverMonths` accurately (`>= 1` automatically suppresses `anti_waste` reminders).
   - Never add unknown properties (`additionalProperties: false` is strictly enforced).
2. Sync the updated catalog into the Flutter bundle so both copies remain byte-identical:
   ```bash
   cp packages/catalog/providers.json apps/client/assets/catalog/providers.json
   ```
3. If the provider exposes a passive usage page suitable for the MV3 extension, add a parser under `apps/extension/src/parsers/` and cover both happy-path and malformed/empty DOM text in `apps/extension/test/parsers.test.mjs`.
4. Update the provider matrix in both `README.md` and `README.zh-CN.md`.
5. Run `bash scripts/verify-all.sh` to confirm schema validation, catalog parity (`diff -u`), extension tests, server tests, live smoke checks, and Flutter deserialization tests all pass.

## Non-Negotiable Compliance Rules

Pull requests that violate QuotaPulse's zero-credential architecture will not be merged:

- **Never** add `chrome.cookies`, `webRequest`, or wildcard `<all_urls>` host permissions to `apps/extension/manifest.json`.
- **Never** transmit cookies, session keys, OAuth tokens, or provider API keys to `apps/server` or any remote third-party endpoint.
- **Never** bypass `assertNoForbiddenKeys` on either `apps/client` or `apps/server`.
- **Never** commit real `.env` files, `.sqlite` databases, or secrets.

## Pull Request Checklist

- [ ] `bash scripts/verify-all.sh` passes locally with exit code `0` (all 6 stages green).
- [ ] `packages/catalog/providers.json` and `apps/client/assets/catalog/providers.json` have zero diff.
- [ ] New server routes or data structures include Vitest coverage in `apps/server/test/`.
- [ ] New Flutter engines, collectors, or UI flows include tests in `apps/client/test/` and pass `flutter --suppress-analytics analyze` with 0 issues.
- [ ] New MV3 extension parsers gracefully return `null` on unrecognized/empty text and emit zero forbidden keys.
- [ ] User-facing docs (`README.md`, `README.zh-CN.md`, `.env.example`, `docker-compose.yml`) are updated when behavior or environment variables change.
