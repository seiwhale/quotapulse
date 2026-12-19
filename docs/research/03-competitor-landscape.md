# Research Report 03: Competitive Landscape & Market White Space (Top 10 Open-Source Tools)

- **Verification Date:** December 2026
- **Scope:** Top 10 active open-source AI quota, usage, and subscription monitoring tools on GitHub

## 1. Top 10 Competitor Matrix

| Rank | Project | Repository | Stars (Dec 2026) | Target Platforms | Core Strengths | Key Pain Points & Gaps |
|---:|---|---|---:|---|---|---|
| 1 | **CodexBar** | `steipete/CodexBar` | 23,830 | macOS, Linux | Broadest catalog (119+ providers), popular macOS menu-bar UX | Menu-bar lag/bloat, macOS Keychain prompt loops, broken iCloud sync, no native Windows or mobile apps |
| 2 | **ccusage** | `ccusage/ccusage` | 19,969 | CLI (Cross-platform) | Fast JSONL log analyzer across 20+ coding agents | No GUI or mobile experience; local token logs diverge from server-side dynamic caps; no multi-device aggregation |
| 3 | **CodeBurn** | `getagentseal/codeburn` | 12,140 | Desktop | Deep task-level spend attribution and cost analytics | Strictly retrospective; no mobile companion, no reset-radar alerting, no cross-device sync |
| 4 | **Claude-Code-Usage-Monitor** | `Maciek-roboblog/Claude-Code-Usage-Monitor` | 8,836 | Python TUI | Strong provenance transparency and burn-rate forecasting | Claude-only; terminal-only UX inaccessible to mainstream subscribers |
| 5 | **claude-swap** | `realiti4/claude-swap` | 5,452 | CLI | Multi-account rotation for Claude CLI power users | Single-provider (Claude CLI only); account-swapping workflow violates vendor ToS comfort zones |
| 6 | **Quotio** | `nguyenphutrong/quotio` | 4,937 | macOS | Local proxy and failover (`CLIProxyAPI`) | Heavy proxy setup; macOS-only; aimed at power-user traffic routing rather than quota management |
| 7 | **Token Monitor** | `Javis603/token-monitor` | 4,729 | Multi-device Web Hub | Self-hosted SSE / Cloudflare Worker multi-device hub | No native iOS or Android app yet; lacks subscription ROI audit and anti-waste notifications |
| 8 | **Claude-Usage-Tracker** | `hamed-elfayome/Claude-Usage-Tracker` | 3,896 | macOS (SwiftUI) | Lightweight native SwiftUI footprint | Limited to Claude + Codex; macOS-only |
| 9 | **Codenotch** | `vinzdg/codenotch` | 3,213 | macOS, Windows + LAN Mobile | Notch HUD across macOS/Windows with mobile companion | Mobile companion works over LAN only; stops updating once away from desk |
| 10 | **BrimDeck** | `MoFeng2223/BrimDeck` | 1,481 | Windows 11 | Polished Windows 11 Dynamic Island utility | Single OS (Windows 11 only); no cross-device sync, mobile alerts, or team features |

## 2. Structural Market Gaps (December 2026)

1. **Desktop-Geek Skew & Mobile Absence:** Eight of the top ten projects are macOS-only menu-bar apps, terminal utilities, or Windows-only HUDs. None delivers a cohesive native **macOS + Windows + iOS + Android** experience that stays useful away from the desk (without LAN-only constraints).
2. **Passive Gauges Instead of Actionable Loops:** Existing monitors stop at showing percentage bars. Almost none close the loop with **two-way notifications** (quota recovery + anti-waste pre-expiration reminders that respect rollover rules), **pace & runway forecasting**, and **30-day subscription ROI / downgrade audits**.
3. **High Setup Friction & Compliance Fragility:** Relying on Keychain scraping, cookie decryption, or local MITM proxies breaks under Windows App-Bound Encryption (`v20`), triggers macOS Keychain loops, and risks vendor ToS enforcement.
4. **Underserved Small Teams:** Individual tools lack lightweight team workspaces where a tech lead can view sanitized seat utilization and receive Slack/Lark/DingTalk/Webhook budget alerts without uploading company API keys to a third-party server.

## 3. QuotaPulse Strategic White Space

QuotaPulse deliberately avoids competing with task-level token cost profilers (`CodeBurn`, `ccusage`) or traffic-routing proxies (`Quotio`, `claude-swap`). Instead, it owns the underserved mainstream + small-team white space:
- **Zero-friction onboarding across all 4 OSes:** Built-in 13-provider catalog (`packages/catalog`) enables instant Smart Subscription Clock setup on mobile or desktop, seamlessly enhanced on desktop via ToS-aligned CLI hooks, official APIs, and a passive MV3 extension.
- **Two-way Reset Radar & Pace Engine:** Unifies all five reset window types into one countdown radar with recovery alerts, rollover-aware anti-waste alerts, and even-use burn-rate forecasting.
- **Subscription ROI Audit & Lightweight Team Workspace:** Aggregates multi-currency spend, flags underused/capped plans before renewal, and provides a self-hostable zero-credential team board and webhook alerting engine.

