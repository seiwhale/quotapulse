# Research Report 02: Technical Quota Collection Feasibility & Compliance Boundaries

- **Verification Date:** December 2026
- **Scope:** Official local CLI interfaces, official Team/Billing APIs, passive browser extension collection, OS sandbox constraints (macOS, Windows, iOS, Android), and vendor Terms of Service boundaries

## 1. Core Reality: No Public Consumer Quota REST API

As of December 2026, **no major frontier AI vendor exposes a public consumer subscription quota REST API**. Any tool claiming automated consumer quota tracking must choose between ToS-aligned local/official interfaces and brittle, high-risk credential scraping.

QuotaPulse strictly enforces a four-tier collection precedence:
1. `official_cli` — Official local CLI hooks and read-only RPC interfaces
2. `official_api` — Official Billing, Org Usage, and Teams Admin REST APIs
3. `browser_ext` — User-installed passive Manifest V3 browser extension pushing sanitized values to `127.0.0.1`
4. `manual_clock` — Smart Subscription Clock powered by `packages/catalog/providers.json`

## 2. Tier 1: ToS-Aligned Local CLI & Official APIs

### 2.1 Claude Code (`official_cli`) & Anthropic Admin (`official_api`)
- **Official Local Interface:** Claude Code exposes an official `statusLine` stdin JSON hook containing `rate_limits.five_hour.{used_percentage, resets_at}` and `rate_limits.seven_day.{used_percentage, resets_at}` (`resets_at` in Unix epoch seconds).
- **Compliance Boundary:** Anthropic Legal & Compliance explicitly forbids third-party OAuth or `sessionKey` intermediation and token extraction. Using `statusLine` avoids touching Keychain, cookies, or OAuth tokens entirely.
- **Team/Org Path:** Anthropic Admin Usage/Cost API provides organization-level spend data; client-side polling maps spend against a user-configured `monthlyBudgetUsd`.

### 2.2 OpenAI Codex (`official_cli`) & OpenAI Org (`official_api`)
- **Official Local Interface:** `codex -s read-only -a never app-server` runs a newline-delimited JSON-RPC server over stdin/stdout. Calling `account/rateLimits/read` returns `primary_window` (5h) and `secondary_window` (7d) usage ratios and reset timestamps without disrupting CLI auth.
- **Team/Org Path:** OpenAI Org Usage/Costs API supports organization spend tracking against a monthly budget cap.

### 2.3 Google Antigravity (`official_cli`)
- **Official Local Interface:** `agy usage --json` and `statusLine` emit structured model-group usage percentages and ISO-8601 `resetsAt` timestamps.
- **Compliance Boundary:** Consumer Gemini CLI OAuth access was shut down on **June 18, 2026**, and Antigravity Terms Section 6 explicitly bans OAuth token extraction. QuotaPulse only invokes the official CLI output.

### 2.4 GitHub Copilot & Grok Build Official APIs (`official_api`)
- **GitHub Copilot:** `GET /users/{user}/settings/billing/premium_request/usage` (and `/orgs/{org}/...`) using a user-supplied read-only PAT. Combined with the June 2026 AI Credits tier limits (1,500 / 7,000 / 20,000), this produces exact `usedPercent` without spoofing VS Code client headers.
- **Grok Build Teams:** Official Teams Admin API (`POST /teams/spend`) reports team spend for local conversion into sanitized pool snapshots.

## 3. Platform & OS Sandbox Constraints

| Platform | Constraint | Impact on Naive Scrapers | QuotaPulse Architectural Solution |
|---|---|---|---|
| **macOS** | Keychain prompt loops on Chrome/Claude secrets; Mac App Store sandbox blocks reading external CLI binaries/files | Persistent password popups, broken OAuth token rotation, MAS rejection | Never read Keychain or cookies; accept pushes via local loopback `127.0.0.1:47821` with high-entropy Bearer token |
| **Windows** | Chromium App-Bound Encryption (`v20`) blocks external processes from decrypting browser cookies | Cookie-reading scrapers fail completely on Chrome/Edge | User-installed passive MV3 extension reads only rendered usage pages when visited and pushes sanitized JSON to `127.0.0.1` |
| **iOS & Android** | Strict OS app sandbox forbids accessing desktop CLI files, local sockets, or third-party browser cookies | Cannot run local CLI hooks or desktop collectors on mobile | Desktop collector pushes sanitized snapshots (zero credentials) to self-hosted sync backend; mobile schedules local notifications + supports zero-cert `ntfy`/Gotify/optional FCM/APNs |

## 4. Zero-Credential Security Architecture

To satisfy vendor compliance and enterprise security expectations:
- **Zero credentials off-device:** OAuth tokens, browser cookies, CLI session files, and official Admin/Billing API keys **never leave the user's local device**.
- **Passive sync backend:** `apps/server` never stores vendor keys and never calls AI provider endpoints; it accepts strictly schema-validated, sanitized snapshots (`providerId`, `windowKey`, `usedPercent`, `resetsAt`, `provenance`, `capturedAt`) and rejects payloads containing sensitive keys (`token`, `cookie`, `key`, `prompt`).
- **Provenance transparency:** Every snapshot retains its exact source (`official_cli`, `official_api`, `browser_ext`, or `manual_clock`) so UI indicators clearly distinguish measured values from Smart Clock estimates.

