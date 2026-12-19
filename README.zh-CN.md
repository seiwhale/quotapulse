# QuotaPulse

[English](./README.md) | **简体中文**

**跨平台 AI 订阅额度倒计时、消耗速率雷达、防浪费提醒与自托管团队支出/额度看板。**

QuotaPulse 覆盖 **13 款主流 AI 编程与智能体订阅产品** 的 5 小时滚动窗口、每周固定锚点、每日 UTC 重置及按月账单/结转周期——基于单套 Flutter 代码原生运行于 **macOS、Windows、iOS 和 Android**，配套零外部数据库依赖的 **Node 22 + 内置 SQLite** 自托管同步服务端与被动采集 **MV3 浏览器扩展**。

## 核心特性

- **多窗口额度雷达**：完整支持 `rolling_from_first_use`（Claude / Codex / Gemini 5 小时滚动窗口）、`fixed_weekly_anchor`（每周固定重置锚点）、`daily_utc`、`monthly_calendar_first` 及 `monthly_billing_day`（自动处理 2 月/4 月月末截断与 `rolloverMonths` 结转规则）。
- **加权消耗速率预测**：在拥有 >= 2 个采样点且跨度 >= 15 分钟时，自动评估消耗节奏（`underused` / `on_track` / `fast` / `critical`）与预计耗尽时间。
- **智能告警防打扰**：存在额度结转（`rolloverMonths > 0`）时自动静默 `anti_waste` 提醒；窗口数据陈旧（`isStale: true`）时抑制噪声告警；支持跨午夜免打扰时段（Quiet Hours）。
- **多来源可信度合并**：按 `official_cli > official_api > browser_ext > manual_clock` 确定性优先级合并，并在高优先级数据陈旧超过 2 小时后允许低优先级接管。
- **自托管团队 Web 看板与推送**：提供零凭证只读团队看板（`/team-board`），并支持 `ntfy`、Slack、Discord 与通用 Webhook 推送告警。

## 系统架构

```text
+-----------------------------------------------------------------------+
|                       本地设备（零凭证出端）                            |
|                                                                       |
|  +-----------------------+     +-----------------------------------+  |
|  | 官方 CLI / 官方 API    |     | 被动式 MV3 浏览器扩展               |  |
|  | - Claude statusLine   |     | - 按站点按需申请可选主机权限         |  |
|  | - Codex JSON-RPC      |     | - 仅解析页面可见 DOM 文本            |  |
|  | - Gemini/Antigravity  |     | - 不申请 chrome.cookies 权限         |  |
|  | - GitHub/Admin APIs   |     +-----------------+-----------------+  |
|  +-----------+-----------+                       |                    |
|              |              POST 127.0.0.1       | (Bearer Token)     |
|              v              /ingest/extension    v                    |
|  +-----------------------------------------------------------------+  |
|  |  Flutter 客户端 (macOS / Windows / iOS / Android)                |  |
|  |  雷达 | 时间线 | 支出与速率 | 团队 | 设置                          |  |
|  |  本地原子 JSON 存储 + .ics 日历导出 + 桌面/移动小组件快照          |  |
|  +--------------------------------+--------------------------------+  |
+-----------------------------------|-----------------------------------+
                                    | HTTPS（仅传输脱敏数值指标）
                                    | 严禁传输 Cookie、Session、Token 或 API Key
                                    v
+-----------------------------------------------------------------------+
|              自托管服务端 (apps/server, Node 22 + SQLite)              |
|  - /v1/auth/*    设备注册、6 位配对码、HMAC-SHA256 JWT                |
|  - /v1/sync/*    来源优先级合并同步 + 递归违禁凭证键拦截              |
|  - /v1/teams/*   团队席位共享、组织 API 池快照、月度预算汇总          |
|  - /v1/alerts/*  ntfy / Slack / Discord / Webhook 定时评估推送        |
|  - /team-board   只读 HTML 团队看板（x-board-token 鉴权）             |
+-----------------------------------------------------------------------+
```

## 支持的 13 款 AI 订阅产品

完整目录定义于 [`packages/catalog/providers.json`](./packages/catalog/providers.json)（Schema v1.0.0），并原样打包至 Flutter 客户端资源中：

| 产品 | 分类 | 套餐档位 | 重置窗口类型 | 支持采集方式 |
| --- | --- | --- | --- | --- |
| **Claude / Claude Code** (`claude`) | 前沿模型 | Free、Pro ($20)、Max 5x ($100)、Ultra 10x ($200，免除 5h 上限)、Team Std ($25)、Team Prem ($125) | 5h 滚动、每周锚点 | `official_cli`、`official_api`、`browser_ext`、`manual_clock` |
| **OpenAI ChatGPT / Codex** (`openai_codex`) | 前沿模型 | Free、Go ($8)、Plus ($20)、Pro ($200)、Business ($25) | 5h 滚动、每周锚点 | `official_cli`、`official_api`、`browser_ext`、`manual_clock` |
| **Google Gemini / Antigravity / Jules** (`google_gemini`) | 前沿模型 | Free、AI Plus ($4.99)、AI Pro ($19.99)、AI Ultra 5x ($99.99)、AI Ultra 20x ($199.99) | 5h 滚动、每周锚点、每日 UTC、Jules 滚动 | `official_cli`、`browser_ext`、`manual_clock` |
| **Grok Build / Cursor** (`grok_build`) | 编程 IDE | X Sub Plus ($8)/Prem ($30)/Super ($100)/Ultra ($200)、Legacy Cursor Pro ($20)/Pro+ ($60)/Ultra ($200) | 每周锚点、月账单日 | `official_api`、`browser_ext`、`manual_clock` |
| **GitHub Copilot** (`github_copilot`) | 编程 IDE | Free、Pro ($10)、Pro+ ($39)、Max ($100)、Business ($19)、Enterprise ($39) | 每月 1 日 UTC、月账单日 | `official_api`、`manual_clock` |
| **Devin & Devin Desktop** (`devin`) | 编程 IDE | Free、Pro ($20)、Max ($200)、Teams ($80)、Enterprise | 每周锚点、每日 UTC、月度 ACU | `browser_ext`、`manual_clock` |
| **AWS Kiro** (`aws_kiro`) | 编程 IDE | Free、Pro ($20)、Pro+ ($40)、Pro Max ($100)、Power ($200) | 每月 1 日 UTC | `manual_clock` |
| **Manus** (`manus`) | 通用智能体 | Free、Pro 20 ($20)、Pro 40 ($40)、Team ($20) | 每日 UTC、月账单日 | `browser_ext`、`manual_clock` |
| **Lovable** (`lovable`) | 通用智能体 | Free、Pro ($25)、Business ($50) | 每日 UTC、每周模拟、月度（1 个月结转） | `browser_ext`、`manual_clock` |
| **Replit Agent** (`replit`) | 通用智能体 | Core ($20)、Pro ($40) | 月账单日（支持结转） | `browser_ext`、`manual_clock` |
| **Augment Code** (`augment_code`) | 编程 IDE | Standard ($20)、Business ($100) | 月账单日 | `manual_clock` |
| **Factory** (`factory`) | 编程 IDE | Free BYOK、Pro ($20)、Plus 5x ($100)、Max 10x ($200) | 月账单日 | `manual_clock` |
| **Amp** (`amp`) | 编程 IDE | Hobby PAYG、Megawatt 20 ($20)、Megawatt 50 ($50)、Gigawatt ($200) | 每日 UTC、月账单日 | `manual_clock` |

## 零凭证与合规保障

QuotaPulse 从架构设计上严格遵守各厂商服务条款，确保敏感凭据永不离端：

1. **绝不抓取 Cookie 或劫持会话**：MV3 浏览器扩展不声明 `chrome.cookies` 或 `webRequest` 权限，仅在用户手动开启对应站点时申请 `optional_host_permissions`，被动解析已打开用量页面的可见文本。
2. **仅限本机回环写入**：扩展采集的脱敏快照仅发往 `http://127.0.0.1:<port>/ingest/extension`，并校验本地 Bearer Token。
3. **客户端与服务端双重凭证拦截**：`apps/client` 与 `apps/server` 均对同步载荷执行递归键名检查，一旦出现 `cookie`、`sessionKey`、`accessToken`、`refreshToken`、`apiKey`、`authorization` 等违禁键，立即返回 HTTP `400 FORBIDDEN_KEY`。
4. **官方 API 密钥仅留存本地**：可选配置的 GitHub PAT 或组织 Admin API Key 仅直连官方账单接口，绝不上传或落盘至 QuotaPulse 同步服务端。
5. **服务端密钥哈希化存储**：恢复密钥、6 位配对码、团队邀请码与看板只读 Token 均仅存储 SHA-256 哈希，并采用恒定时间比对验证。

## 快速开始

### 1. 运行 Flutter 客户端（macOS / Windows / iOS / Android）

需要 Flutter stable（Dart SDK `>= 3.3.0`）。

```bash
cd apps/client
flutter --suppress-analytics pub get
flutter --suppress-analytics run -d macos      # 或 windows / ios / android
```

### 2. 使用 Docker Compose 自托管服务端（含 `ntfy` 推送与团队 Web 看板）

```bash
cp .env.example .env
# 生成强随机密钥并填入 .env 的 JWT_SECRET：
openssl rand -hex 32

# 启动 QuotaPulse 同步与团队服务端（默认 http://127.0.0.1:8787）
docker compose up -d

# 可选：同时启动自托管 ntfy 推送中继（默认 http://127.0.0.1:8090）
docker compose --profile ntfy up -d

# 健康检查
curl http://127.0.0.1:8787/health
```

**团队只读 Web 看板**：在创建团队工作区（通过 `POST /v1/teams` 或 Flutter 客户端的「团队」标签页）后，复制生成的只读 Token（`qp_ro_...`），浏览器访问：

```text
http://<你的服务器>:8787/team-board
```

输入只读 Token（前端通过 `x-board-token` 请求头访问 `GET /v1/board/summary`），即可在不暴露任何成员凭证的前提下实时查看团队席位额度、组织 API 池用量与月度预算消耗。

**消息推送告警与团队 Webhook**：
- **个人推送通道**（`ntfy`、`gotify`、`webhook`、`fcm`、`apns`）：通过 `PUT /v1/alerts/channels`（或客户端「设置」页）配置，指向 `https://ntfy.sh/<你的主题>` 或自托管中继地址 `http://ntfy/quotapulse`。
- **团队 Webhook**（`slack`、`feishu`、`dingtalk`、`discord`、`generic`）：通过 `POST /v1/teams/:workspaceId/webhooks` 为指定工作区注册团队通知。

### 3. 侧载 MV3 浏览器扩展（Chrome / Edge / Brave）

1. 打开 `chrome://extensions` 并启用**开发者模式**。
2. 点击**加载已解压的扩展程序**，选择仓库内的 `apps/extension/` 目录。
3. 打开 QuotaPulse 扩展弹窗，填入 Flutter 桌面端「设置」页显示的本机回环端口与 Bearer Token，并按需勾选希望采集的用量站点。
4. 访问已授权的用量页面（如 `claude.ai/settings/usage`、`chatgpt.com/codex/settings/usage`），扩展将被动解析可见额度并推送至 `127.0.0.1`。

### 4. 本地端到端全量验证

```bash
bash scripts/verify-all.sh
```

一次性执行目录 Schema 校验与一致性对比、MV3 扩展语法与解析单测、服务端 TypeScript 类型检查/构建/Vitest 单测、编译产物实时 HTTP 冒烟测试，以及 Flutter `analyze` 与单元测试。

## 设计与调研文档

- [系统设计规格书](./docs/specs/2026-12-19-quotapulse-design.md)
- [调研 01：AI 智能体产品与额度重置机制](./docs/research/01-agent-products-and-resets.md)
- [调研 02：合规技术采集可行性分析](./docs/research/02-technical-collection-feasibility.md)
- [调研 03：竞品格局与差异化定位](./docs/research/03-competitor-landscape.md)
- [贡献指南](./CONTRIBUTING.md)

## 开源协议

本项目基于 MIT 协议开源，详见 [LICENSE](./LICENSE)。
