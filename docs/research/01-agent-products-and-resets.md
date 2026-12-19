# Research Report 01: Global AI Agent Products, Pricing Tiers & Quota Reset Mechanics

- **Verification Date:** December 2026
- **Scope:** 13 global AI Agent subscription products across Frontier dual-window assistants, IDE/coding agents, and general/web-builder agents
- **Data Lineage:** Direct source of truth for `packages/catalog/providers.json`

## 1. Taxonomy of Quota Reset Window Types

Across all 13 surveyed products, subscription quota mechanics reduce to five deterministic reset primitives:

| `windowType` | Reset Semantics | Representative Products |
|---|---|---|
| `rolling_from_first_use` | Countdown starts upon the first billable message/task and resets after a fixed `durationHours` (5h or 24h) | Claude (5h), OpenAI Codex (5h), Google Antigravity Pro/Ultra (5h), Jules (24h) |
| `fixed_weekly_anchor` | Resets once per week at an account-specific day-of-week + hour/minute anchor (or fixed Mon 00:00 UTC) | Claude Weekly, OpenAI Codex Weekly, Grok Build X-Sub, Devin, Lovable weekly sim |
| `daily_utc` | Resets daily at a fixed UTC hour (typically `00:00 UTC`), zero rollover | Manus daily bucket, Lovable daily credits, Google Code Assist daily, Devin Pro daily, Amp daily uploads |
| `monthly_calendar_first` | Resets on the 1st of every calendar month at `00:00 UTC` | AWS Kiro (all tiers), GitHub Copilot Free & legacy annual plans |
| `monthly_billing_day` | Resets on the subscriber's monthly renewal day (clamped to month-end on 29/30/31) | GitHub Copilot AI Credits, Legacy Cursor, Manus/Lovable/Replit/Augment/Factory/Amp monthly, Devin Enterprise ACU |

## 2. Frontier Dual-Window Agents

### 2.1 Claude / Claude Code (`claude`)
- **Usage Page:** `https://claude.ai/settings/usage`
- **Tiers:** Free ($0), Pro ($20/mo), Max ($100/mo, 5x capacity), Ultra ($200/mo, 10x weekly capacity, **waives 5-hour cap**), Team Standard ($25/seat/mo), Team Premium ($125/seat/mo).
- **Windows:** `five_hour` (`rolling_from_first_use`, 5h, unit `percent`, waived on Ultra) + `weekly` (`fixed_weekly_anchor`, 0 rollover, unit `percent`).
- **Supported Sources:** `official_cli` (`statusLine`), `official_api` (Anthropic Admin API), `browser_ext`, `manual_clock`.

### 2.2 OpenAI ChatGPT / Codex (`openai_codex`)
- **Usage Page:** `https://chatgpt.com/codex/settings/usage`
- **Tiers:** Free ($0), Go ($8/mo), Plus ($20/mo), Pro ($200/mo, **waives 5-hour cap**), Business ($25/seat/mo).
- **Windows:** `five_hour` (`rolling_from_first_use`, 5h, waived on Pro) + `weekly` (`fixed_weekly_anchor`, 0 rollover).
- **Speed Multipliers:** Fast mode consumes **2–2.5x** quota; Ultrafast mode consumes **6–8x** quota.
- **Supported Sources:** `official_cli` (`codex app-server`), `official_api` (OpenAI Org Usage), `browser_ext`, `manual_clock`.

### 2.3 Google Gemini / Antigravity / Jules (`google_gemini`)
- **Usage Page:** `https://gemini.google.com/`
- **Tiers:** Free ($0, weekly Antigravity + 15 Jules tasks/day), AI Plus ($4.99/mo), AI Pro ($19.99/mo, 5h + weekly + 100 Jules/day), AI Ultra 5x ($99.99/mo), AI Ultra 20x ($199.99/mo, 300 Jules/day).
- **Windows:** `five_hour` (`rolling_from_first_use`, 5h on Pro/Ultra), `weekly` (`fixed_weekly_anchor`), `jules_daily` (`rolling_from_first_use`, 24h), `code_assist_daily` (`daily_utc`, 00:00 UTC).
- **Supported Sources:** `official_cli` (`agy usage --json`), `browser_ext`, `manual_clock`.

## 3. IDE & Coding Agents

### 3.1 Grok Build / Cursor (`grok_build`)
- **Usage Page:** `https://grok.com/dashboard/usage`
- **X Sub Tiers (Weekly Pool):** Plus ($8/mo), Premium ($30/mo), Super ($100/mo), Ultra ($200/mo) — `weekly` (`fixed_weekly_anchor`, 0 rollover).
- **Legacy Cursor Tiers (Monthly Pool):** Pro ($20/mo), Pro+ ($60/mo), Ultra ($200/mo) — `monthly` (`monthly_billing_day`, 0 rollover).
- **Supported Sources:** `official_api` (Grok Build Teams Admin API), `browser_ext`, `manual_clock`.

### 3.2 GitHub Copilot (`github_copilot`)
- **Usage Page:** `https://github.com/settings/copilot`
- **Tiers (June 2026 AI Credits, $0.01/credit):** Free ($0), Pro ($10/mo, 1,500 credits), Pro+ ($39/mo, 7,000 credits), Max ($100/mo, 20,000 credits), Business ($19/seat/mo, 1,900 credits), Enterprise ($39/seat/mo, 3,900 credits).
- **Windows:** `monthly` (`monthly_billing_day`, or `monthly_calendar_first` on Free/legacy annual plans; 0 rollover; unit `credits`).
- **Supported Sources:** `official_api` (GitHub Billing Usage REST API), `manual_clock`.

### 3.3 Devin & Devin Desktop (`devin`, formerly Windsurf)
- **Usage Page:** `https://app.devin.ai/`
- **Tiers:** Free ($0), Pro ($20/mo, daily + weekly), Max ($200/mo, weekly), Teams ($80 flat/mo, weekly), Enterprise (custom contract, monthly ACU).
- **Windows:** `daily` (`daily_utc`, 00:00 UTC on Pro), `weekly` (`fixed_weekly_anchor`), `monthly_acu` (`monthly_billing_day` on Enterprise).
- **Supported Sources:** `browser_ext`, `manual_clock`.

### 3.4 AWS Kiro (`aws_kiro`)
- **Usage Page:** `https://kiro.dev/`
- **Tiers:** Free ($0, 50 credits), Pro ($20/mo, 1,000), Pro+ ($40/mo, 2,000), Pro Max ($100/mo, 5,000), Power ($200/mo, 10,000).
- **Windows:** `monthly` (`monthly_calendar_first`, 1st of month 00:00 UTC, 0 base rollover; optional add-on packs carry 12-month validity; unit `credits`).
- **Supported Sources:** `manual_clock`.

### 3.5 Augment Code (`augment_code`), Factory (`factory`), and Amp (`amp`)
- **Augment Code** (`https://www.augmentcode.com/`): Standard ($20/mo, $20 pool) and Business ($100/seat/mo, $100 pool); `monthly` (`monthly_billing_day`, 0 rollover, unit `usd`). Sources: `manual_clock`.
- **Factory** (`https://factory.com/`): Free BYOK ($0), Pro ($20/mo), Plus ($100/mo, 5x), Max ($200/mo, 10x); `monthly` (`monthly_billing_day`, 0 rollover, unit `percent`). Sources: `manual_clock`.
- **Amp** (`https://ampcode.com/`): Hobby ($0 PAYG), Megawatt 20 ($20/mo, $20 credits), Megawatt 50 ($50/mo), Gigawatt ($200/mo); `daily_uploads` (`daily_utc`, 00:00 UTC) + `monthly` (`monthly_billing_day`, 0 rollover, unit `usd`). Sources: `manual_clock`.

## 4. General & Web-Builder Agents

### 4.1 Manus (`manus`)
- **Usage Page:** `https://manus.im/`
- **Tiers:** Free ($0, 300 daily credits / 1,500 monthly cap), Pro 20 ($20/mo, 4,000/mo), Pro 40 ($40/mo, 8,000/mo), Team ($20/seat/mo).
- **Windows:** `daily` (`daily_utc`, 00:00 UTC, 0 rollover) + `monthly` (`monthly_billing_day`, 0 rollover, unit `credits`).
- **Supported Sources:** `browser_ext`, `manual_clock`.

### 4.2 Lovable (`lovable`)
- **Usage Page:** `https://lovable.dev/`
- **Tiers:** Free ($0, 5 daily credits / 30 monthly cap), Pro ($25/mo, 100/mo), Business ($50/mo, 100/mo).
- **Windows:** `daily` (`daily_utc`, 00:00 UTC, 0 rollover), `weekly_sim` (`fixed_weekly_anchor`, Mon 00:00 UTC, 0 rollover), `monthly` (`monthly_billing_day`, **`rolloverMonths: 1`** on Pro/Business, unit `credits`).
- **Supported Sources:** `browser_ext`, `manual_clock`.

### 4.3 Replit Agent (`replit`)
- **Usage Page:** `https://replit.com/settings/usage`
- **Tiers:** Core ($20/mo, 0 rollover), Pro ($40/mo, **`rolloverMonths: 2`**).
- **Windows:** `monthly` (`monthly_billing_day`, unit `usd`).
- **Supported Sources:** `browser_ext`, `manual_clock`.

## 5. Rollover vs. Anti-Waste Policy Summary

Anti-waste expiration alerts must only fire on non-rollover windows (`rolloverMonths === 0`). Windows with `rolloverMonths >= 1` — specifically **Lovable Pro/Business monthly** (`rolloverMonths: 1`) and **Replit Pro monthly** (`rolloverMonths: 2`) — are automatically excluded from pre-reset expiration nags to prevent false-positive notifications.

