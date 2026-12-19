# QuotaPulse — AI Agent 订阅额度与重置管家设计文档

- **日期**：2026-12-19
- **状态**：Draft（待 Builder Check 与用户评审确认）
- **仓库形态**：完整开源项目（拟托管至 GitHub，MIT 协议）
- **目标平台**：macOS、Windows、iOS、Android + 极简 Chrome/Edge 辅助扩展 + 可自托管轻量同步/团队后端

---

## 1. 项目意图与定位（Intent & Why）

2026 年主流 AI Agent 订阅（Claude / Claude Code、OpenAI ChatGPT / Codex、Google Gemini / Antigravity / Jules、Grok Build / Cursor、GitHub Copilot、Devin Desktop / Windsurf、AWS Kiro、Manus、Lovable、Replit 等）普遍采用复杂的动态算力池与多窗口重置规则（5 小时滚动窗口、账号固定周重置日、每日 00:00 UTC、月账单日）。

现有开源工具（如 CodexBar、ccusage、CodeBurn）高度集中在 macOS 极客桌面菜单栏，存在三个显著缺口：
1. **缺少真正可用的跨端与移动端体验**：离开电脑后无法感知额度恢复或即将过期，App Store / Android 尚无成熟的跨端产品。
2. **停留在被动进度条**：未形成「重置恢复提醒 + 剩余额度即将清零防浪费提醒 + 消耗节奏预警 + 订阅账单与吃灰体检」闭环。
3. **大众订阅用户与中小团队门槛高**：纯网页/手机玩家不会折腾 CLI 抓取；团队负责人缺少轻量的全队订阅水位与预算告警看板。

**QuotaPulse** 定位为面向**大众 AI 订阅玩家与中小团队**的跨平台「AI 订阅额度管家」：零门槛开箱即用，桌面端可合规增强精准自动采集，手机端随时接收双向提醒与查看状态，团队可汇总预算与接收 Webhook 告警。

---

## 2. 目标、非目标、反目标与硬约束

### Goals（目标）
- **G1 统一重置雷达与双向提醒**：将 13+ 主流 Agent 的不同重置机制统一为清晰的时间轴与倒计时，同时支持「额度恢复提醒」和「重置前剩余额度防浪费提醒」。
- **G2 消耗节奏与可用时长预测**：基于历史快照计算 5h / 7d / 月度消耗节奏（Pace）与预计耗尽时间（Runway），给出早于触顶的预警。
- **G3 双轨低门槛接入**：手机/纯网页用户通过内置套餐规则库「零配置开箱即用」（Smart Subscription Clock）；桌面用户可通过官方本地 CLI 接口、官方团队 API 与极简浏览器插件实现自动化精准采集。
- **G4 订阅账单与 ROI 吃灰体检**：聚合多平台月度订阅支出、利用率评分、续费前提醒和升降档建议。
- **G5 轻量团队额度看板**：支持团队工作空间、成员状态汇总、企业/团队官方 API 接入与 Slack / 飞书 / 钉钉 / 通用 Webhook 告警。
- **G6 可直接开源发布的高质量工程**：独立 Git 仓库，清晰 Monorepo 结构、完整文档（含调研报告）、自动化测试与 GitHub Actions CI/Release 工作流。

### Non-Goals（明确不做）
- 不做重度多 Agent 并发任务编排、自动换号代理（如 CLIProxyAPI 代理转发）或终端自动注入恢复命令。
- 不做云端代登、不代存任何用户的 AI 账号密码、Cookie 或 OAuth Refresh Token。
- 不做深度代码级 Token 成本归因/按任务类型语义分类（留给 CodeBurn / ccusage 类开发者专精工具）。

### Anti-Goals（反目标——即使技术可用也视为失败）
- 触发 macOS Keychain 循环弹窗或破坏用户原版 CLI 的 OAuth Token 轮换。
- 违反 Anthropic / Google Antigravity 2026 年 OAuth 合规条款，导致用户账号被封禁。
- 桌面托盘常驻占用过高内存/CPU，或移动端必须与电脑在同一局域网才可用。

### Hard Constraints（硬约束）
- **零凭证离机（严格覆盖个人与团队 Admin Key）**：*（设计决策）* 任何 AI 服务的 OAuth Token、Cookie、本地数据库文件及官方 Admin/Billing API Key 均**只留在用户本地设备**；`apps/server` 作为纯被动接收的脱敏汇总与通知服务，不保存任何厂商密钥、不向 AI 厂商发起拉取请求。团队管理员通过桌面客户端定期拉取官方 Team/Org API 并将脱敏池化快照推送至团队空间，既消除双端重复实现，又保证自托管/共享后端零凭证泄露风险。
- **官方接口优先**：桌面采集严格遵循 `官方本地 CLI Hook/RPC → 官方 Admin/Billing API → 用户显式安装的被动浏览器插件 → 手动订阅时钟` 的优先级。
- **iOS/Android 沙盒限制**：移动端不尝试内置 WebView 抓取官网 Cookie；自动精准数据由桌面端 Daemon 推送至同步服务，纯移动端用户默认走智能订阅时钟 + 官方 Billing/Admin API Key 直连。
- **开源自托管零外部依赖**：同步/团队后端默认仅依赖内置 SQLite（零 SMTP、零 Redis、零外部数据库），单容器 Docker 或直接 `node` 启动即可完整运行；同时客户端支持完全不连后端的纯本地离线模式。

---

## 3. 备选架构与选型决策（Approaches）

在评审阶段比较了三套真实可行方案：

| 方案 | 技术栈 | 核心优势 | 主要取舍 |
|---|---|---|---|
| **方案 A（已选）** | **Flutter 四端客户端** + **TypeScript 轻量同步/团队后端** + **MV3 浏览器扩展** | 一套代码原生覆盖 macOS / Windows / iOS / Android；移动端原生体验、小组件与通知适配成熟；无 Electron 内存膨胀；本机已备 Flutter 工具链 | 团队 Web 看板需通过 Flutter Web 或薄管理页补充；各端原生小组件需少量 Swift/Kotlin 桥接 |
| 方案 B | Tauri 2（Rust + React）四端 + TS/Rust 后端 + 扩展 | 前端贡献门槛最低，Web 控制台 100% 复用 | Tauri 2 移动端本质为 WebView 壳，原生手感、后台调度与商店适配弱于 Flutter |
| 方案 C | Rust 无头桌面 Daemon + 独立移动 App + 独立 Web 控制台 | 单端极致轻量 | 三套独立代码与 UI，研发维护成本高，普通用户上手链路碎裂 |

**决策**：用户确认采用 **方案 A**，以四端一致开箱体验与移动端可用性为第一优先级，同时为团队场景提供由后端直接托管的轻量只读 Web 看板页（极简静态页复用同一 REST API），兼顾团队负责人浏览器查看需求。

---

## 4. 全球主流 Agent 规则库与配额模型（Provider Catalog）

内置共享声明式规则库 `packages/catalog/providers.json`（供 Flutter 客户端、TS 后端与浏览器扩展共用），首批内置 **13 个全球头部 AI Agent 订阅产品**（基于 2026 年 12 月核实数据），支持用户自定义新增产品与离线更新规则。

### 4.1 支持的重置窗口类型（Window Types）
1. `rolling_from_first_use`：从首条消息触发起算固定时长（如 Claude Pro/Max、Codex Plus、Antigravity Pro 的 **5 小时滚动窗口**；Jules 的 **24 小时滚动窗口**）。
2. `fixed_weekly_anchor`：按账号永久固定的「星期几 + 时分（含时区）」每周重置（如 Claude 周限、Codex 周限、Grok Build X 订阅周池）。
3. `daily_utc`：每日固定 UTC 时刻重置（如 Manus、Lovable 每日 00:00 UTC；Code Assist 每日配额）。
4. `monthly_calendar_first`：每月 1 日 00:00 UTC 重置（如 AWS Kiro、GitHub Copilot 旧年付、Lovable 成员限额）。
5. `monthly_billing_day`：按用户订阅账单日每月重置（如 GitHub Copilot AI Credits、Cursor 旧版、Manus/Lovable/Replit 月度积分、Devin Enterprise ACU），自动处理 29/30/31 日月末对齐。

### 4.2 首批内置产品矩阵（13 家）
- **Frontier 双窗口阵营**：Claude / Claude Code（Pro/Max/Ultra/Team）、OpenAI ChatGPT / Codex（Plus/Pro/Business，含 Fast 2–2.5x / Ultrafast 6–8x 提醒）、Google Gemini & Antigravity（AI Plus/Pro/Ultra 5x/20x + Jules 24h + Code Assist 日限）。
- **IDE 与编码 Agent 阵营**：Grok Build / Cursor（X 订阅周池 + Legacy 月池）、GitHub Copilot（AI Credits Pro/Pro+/Max/Business/Ent）、Devin & Devin Desktop（原 Windsurf，日+周/周/月 ACU）、AWS Kiro（月度精细积分 + 12 个月加购包）、Augment Code（团队美元池）、Factory、Amp。
- **通用与建站 Agent 阵营**：Manus（日 00:00 UTC + 月账单日多桶积分）、Lovable（日+周+月且支持 1 个月滚存）、Replit Agent（月度积分 + Pro 2 个月滚存）。

### 4.3 数据来源与可信度标签（Provenance）
每个配额快照必须携带明确的来源标签，UI 上直观区分「实测」与「推算」，避免误导用户：
- `official_cli`：来自官方本地 CLI Hook / JSON-RPC（Claude Code `statusLine`、Codex `app-server`、Antigravity `agy usage --json`）。
- `official_api`：来自官方 Team/Admin/Billing API（Anthropic Admin、OpenAI Org Usage、Grok Build Teams Admin、GitHub Copilot Billing/Device Flow）。
- `browser_ext`：来自用户显式安装的被动浏览器插件（访问官网 Usage 页面时解析页面/接口响应并仅发往本地桌面端）。
- `manual_clock`：来自「智能订阅时钟」（按规则库 + 用户设定的账单日/锚点/手动触发计时计算）。

---

## 5. 核心功能模块与交互设计

### 模块 1：统一重置雷达 & 双向提前提醒
- **首页总览（Radar）**：
  - 顶部焦点卡片高亮两类最紧急事项：① 最近即将重置/已触顶待恢复的窗口；② 即将清零且剩余额度充裕的「防浪费」窗口。
  - 卡片列表按紧迫度或自定义顺序展示所有已启用的订阅，每张卡片同时呈现**双窗口进度条**（如 `5h 窗口` + `7天周限`）、本地化精确重置时间（如 `今天 14:20 · 剩 1h 12m`）以及 Provenance 来源徽章。
  - 桌面端（macOS 菜单栏 / Windows 系统托盘）提供常驻精简 Popover，点击即看全部倒计时，支持固定 1–2 个主力服务的图标摘要。
- **重置日历/时间轴（Timeline）**：按今天 / 未来 7 天 / 本月列出所有配额重置与订阅续费节点，支持导出 `.ics` 日历订阅。
- **双向通知引擎**（支持全局免打扰时段 Quiet Hours 与单服务静音）：
  1. **额度恢复提醒**：当某窗口曾进入高水位（默认 ≥80%）或触顶后，在**重置前 N 分钟**（默认 15 分钟）和**重置完成瞬间**发出提醒。
  2. **防浪费清零提醒**：在窗口重置前（5h 窗口默认提前 45 分钟、日/周/月窗口可配提前 3h/24h），若剩余可用额度 ≥ 设定阈值（默认 30%）且未标记忽略，提醒用户合理利用即将作废的额度（跳过支持 Rollover 的滚存窗口）。
  3. **高消耗与节奏预警**：已用达到 75% / 90% / 100% 阈值，或预测将提前耗尽时推送。
  4. **数据陈旧提示**：桌面自动采集超过阈值未刷新（如电脑休眠 >2h）时，卡片降级标灰显示 `Stale`，不误发错误告警。

### 模块 2：消耗节奏预测（Pace & Runway Engine）
- **均匀基线（Even-Use Guide）**：在进度条上标出当前时间周期的「时间进度刻度线」（例如 7 天过去 40%，刻度线在 40% 处），一眼看出是超速还是富裕。
- **加权燃尽预测**：基于当前窗口内至少 2 个有效快照（跨度 ≥15 分钟）计算加权消耗速率，输出：
  - `projectedDepletionAt`（预计触顶时刻）与 `projectedEndUsagePercent`（周期结束预计总用量）。
  - 4 级节奏状态：`Underused`（偏低/易浪费）、`OnTrack`（稳健）、`Fast`（偏快，预计提前触顶）、`Critical`（即将耗尽）。
- **场景化建议**：例如检测到周限 `Fast` 时提示切换到更轻量档位或关闭 6x–8x 极速倍率；检测到 `Underused` 且临近重置时给出剩余可用提示。

### 模块 3：双轨接入（Smart Clock + 合规自动采集）
- **轨道一：零门槛智能订阅时钟（全端可用，纯手机即可用）**
  - 向导式添加订阅：选择产品（如 Claude）→ 选择套餐（Pro/Max/Ultra）→ 自动带出月费与全部窗口规则 → 填写周重置日/月账单日即可生效。
  - 针对 `rolling_from_first_use`（如 5h 窗口），提供一键 **「开始本轮计时」** 按钮（或快捷校准「距离重置还有 X 小时 Y 分钟」），立即生成精确本地倒计时与到期提醒，同时支持手动快记当前大致用量百分比（25%/50%/75%/已触顶）。
- **轨道二：桌面端合规自动采集（macOS / Windows 可选增强）**
  - **本地回环接收器（`127.0.0.1:47821`）**：桌面端启动时自动生成随机高熵 Bearer Token 存入本地配置，供官方 CLI Hook 与浏览器插件单向推送快照。
  - **内置采集适配器与协议契约（Schema 容错解析 + 完整夹具测试）**：
    1. **Claude Code 官方 `statusLine` Hook**：提供一键生成脚本，将 Claude Code stdin JSON 中的 `rate_limits.five_hour.{used_percentage, resets_at}` 与 `rate_limits.seven_day.{used_percentage, resets_at}`（Unix 秒级时间戳）转发至本地回环接口，完全不接触 Keychain 或 OAuth Token。
    2. **Codex CLI 本地 JSON-RPC**：只读模式启动 `codex -s read-only -a never app-server`（newline-delimited JSON-RPC over stdin/stdout），调用 `account/rateLimits/read` 解析 `primary_window`（5h）与 `secondary_window`（7d）重置时间与已用比例；未安装时静默跳过。
    3. **Google Antigravity 官方 CLI**：定时执行 `agy usage --json`，按模型组解析 5h 与周限百分比及 ISO-8601 `resetsAt`。
    4. **官方 Billing / Admin API（桌面与移动端均可用）**：
       - **GitHub Copilot**：使用官方 REST Billing API（`GET /users/{user}/settings/billing/premium_request/usage` 或 `/orgs/{org}/...`，用户提供只读 PAT），结合所选套餐月度 AI Credits 上限（1,500 / 7,000 / 20,000）与每月 1 日 00:00 UTC（或账单日）换算 `usedPercent` 与 `resetsAt`，全程不伪造 VS Code 请求头。
       - **仅报支出/用量的 Admin API（OpenAI Org Usage、Anthropic Admin、Grok Build Teams Admin）**：按用户/团队配置的月度预算上限（`monthlyBudgetUsd`，默认取套餐额度或团队月预算）换算为 `usedPercent`（`unit: "usd"`）与月结重置时间，同时驱动个人/团队预算水位与 Radar 卡片。
    5. **极简被动浏览器扩展（Chrome/Edge MV3）**：仅在用户自己主动访问 `claude.ai/settings/usage`、`chatgpt.com/codex/settings/usage`、`grok.com/dashboard/usage`、`gemini.google.com` 等设置页时，经用户授权后提取已渲染的额度百分比与重置时间戳，发往本地 `127.0.0.1:47821`。绝不后台偷登、不读取 Cookie 字符串、不上传云端。

### 模块 4：订阅账单与 ROI 吃灰体检
- **账单总览**：按币种（支持 USD / CNY / EUR / JPY 及可配置汇率）汇总所有订阅的月度/年度总支出、按产品占比图与「未来 7 天待续费」清单。
- **月度利用率与 ROI 体检**：
  - 结合过去 30 天的窗口峰值使用率与活跃天数，为每个订阅计算 `0–100` 利用率评分与 `健康 / 轻度闲置 / 严重吃灰 / 频繁触顶` 标签。
  - 自动生成可执行建议：例如「连续 2 个月峰值利用率 <25% → 建议降档或暂停，预计月省 $80」；「本月触顶 ≥6 次 → 建议升级档位」。
  - 支持在续费日前 3 天自动推送「续费复盘提醒」。

### 模块 5：轻量团队额度看板（Team Workspace）
- **低摩擦协作与权限边界** *（设计决策）*：团队管理员创建 Workspace 生成邀请码，成员可按订阅粒度**勾选允许共享给团队**的项目（个人私用订阅默认不同步给团队）。普通成员仅可见团队聚合总水位与自己共享的席位；管理员可见全队成员脱敏席位明细并管理预算与告警规则。
- **数据汇总（纯被动接收，零密钥上云）**：① 成员端上传的脱敏席位水位（产品、套餐、百分比、重置时间、昵称，无对话与凭证）；② 管理员在本地客户端拉取官方 Team/Org API 后上传的脱敏池化预算快照（`POST /v1/teams/:id/pool-snapshots`）。
- **团队 Web 只读看板 & Webhook 告警**：
  - 后端内置只读 Web 看板页面（`/team-board`），通过管理员可轮换的**只读能力令牌（Capability Token，URL 查询参数或页面输入）**鉴权，浏览器打开即可查看月度预算进度、席位分布与高消耗预警。
  - 告警推送支持 **Slack、飞书（Lark）、钉钉、Discord 及通用 JSON Webhook**，触发条件包括：团队月预算达 75%/90%/100%、共享池触顶、成员席位持续低利用率月报。

---

## 6. 系统架构、数据模型与同步安全协议

### 6.1 Monorepo 仓库结构（独立 Git 仓库，拟发布至 GitHub）
项目将以独立仓库目录 `/Users/seiwhale/Nocode/quotapulse` 构建：
```text
quotapulse/
├── packages/
│   └── catalog/                # 13+ 主流 Agent 订阅套餐与重置规则 JSON Schema 与规则库
├── apps/
│   ├── client/                 # Flutter 跨平台客户端（macOS / Windows / iOS / Android）
│   │   ├── lib/
│   │   │   ├── core/           # 规则引擎、重置计算、节奏预测、ROI 分析、提醒调度
│   │   │   ├── data/           # SQLite 本地仓库、脱敏快照同步客户端
│   │   │   ├── collectors/     # 桌面端采集器（本地 HTTP 回环 + CLI Hook/RPC + 官方 API）
│   │   │   ├── features/       # Radar 首页 / Timeline 日历 / Billing 体检 / Team 看板 / Settings
│   │   │   └── platform/       # 托盘/菜单栏管理、OS 通知、移动端小组件桥接接口
│   │   └── test/               # 核心算法、规则引擎、UI Widget 单元测试
│   ├── server/                 # TypeScript (Node 22 + Hono + SQLite) 同步与团队后端
│   │   ├── src/
│   │   │   ├── routes/         # /v1/auth, /v1/sync, /v1/teams, /v1/webhooks, /team-board
│   │   │   ├── services/       # 推送调度、Webhook 格式化（Slack/飞书/钉钉）、团队聚合
│   │   │   └── db/             # SQLite Schema 与迁移（支持 Docker 单容器部署）
│   │   ├── public/             # 轻量只读团队 Web 看板静态页面
│   │   └── test/               # API 集成测试与 Webhook 测试
│   └── extension/              # Chrome / Edge Manifest V3 极简被动采集扩展
├── docs/
│   ├── research/               # 本次 3 路调研完整报告沉淀（产品矩阵 / 技术路径 / 竞品分析）
│   └── specs/                  # 本设计文档与实施计划
├── .github/workflows/          # CI（Dart/Flutter + Node 测试）与多端 Release 构建工作流
├── docker-compose.yml          # 后端一键自托管编排
└── README.md                   # 中英双语开源说明与架构图
```

### 6.2 核心数据模型（客户端与服务端对齐）
1. **Subscription（订阅项）**：`id`, `providerId`, `tierId`, `customLabel`, `monthlyPrice`, `currency`, `billingDay` (1–31), `weeklyResetAnchor` (`dayOfWeek`, `hour`, `minute`, `timezone`), `sourceMode` (`manual_clock | auto_desktop | official_api | browser_ext`), `shareToTeamId`, `alertConfig`（提前提醒分钟数、防浪费阈值、静音开关）。
2. **QuotaWindowState（当前窗口状态）**：`subscriptionId`, `windowKey` (`five_hour | weekly | daily | monthly | model_specific`), `windowType`, `usedPercent` (0–100, nullable), `usedCredits`, `totalCredits`, `resetsAt` (ISO-8601 UTC), `startedAt`, `provenance`, `capturedAt`, `isStale`, `rolloverMonths`.
3. **UsageSnapshotHistory（历史快照表）**：按窗口留存采样点（`subscriptionId`, `windowKey`, `usedPercent`, `capturedAt`），用于计算 Pace/Runway 消耗曲线与过去 30 天 ROI 利用率（本地默认保留 90 天，支持 CSV/JSON 导出）。
4. **TeamWorkspace & TeamMemberSnapshot**：`workspaceId`, `name`, `inviteCodeHash`, `monthlyBudgetUsd`, `webhooks[]`, 以及成员上传的脱敏 `QuotaWindowState` 摘要与官方团队 API 聚合记录。

### 6.3 跨端同步、零依赖鉴权与四端通知策略
- **离线优先（Local-First）**：所有单机核心功能（智能时钟、本地提醒、桌面采集、节奏预测、账单体检）在不配置后端时 100% 可用。
- **零 SMTP 设备配对鉴权与多租户策略** *（设计决策）*：
  - 不依赖任何外部邮件服务器。首次使用调用 `POST /v1/auth/register`（支持 `REGISTRATION_MODE=open|invite_only` 环境变量控制，自托管默认 `open`，可选 `SERVER_INVITE_CODE`）创建账号并签发首台设备 Bearer JWT + 恢复口令；新增设备（如手机端）通过在已登录桌面端生成 **5 分钟有效的 6 位配对码 / QR 码**（`POST /v1/auth/pairing-code` → `POST /v1/auth/pair`）完成免密绑定。
  - 增量 Upsert 同步（`POST /v1/sync/push`、`GET /v1/sync/pull?since=`），冲突解决：`QuotaWindowState` 按更高可信度 Provenance + 更新 `capturedAt` 胜出；`Subscription` 配置按 `updatedAt` LWW。
  - **数据最小化校验**：同步接口经严格白名单 Schema 校验，直接拒绝含 `token`/`cookie`/`key`/`prompt` 等敏感键的请求。
- **四端及时通知策略（解决无 FCM/APNs 密钥时的 5h 及时推送）** *（设计决策）*：
  - **桌面端**：本地常驻定时调度器触发原生 OS 通知（macOS Notification Center / Windows Toast）。
  - **移动端本地调度**：每次同步拿到新 `resetsAt` 后，立即注册本地精准未来通知（离线亦准时生效），并配合前台恢复刷新。
  - **自托管零证书即时推送（内置 `ntfy` / Gotify / Webhook 通道）**：针对自托管场景没有 Apple/Google 推送证书时，桌面端触发新 5h 窗口或高水位告警推送到 `apps/server` 后，服务端内置定时检查器不仅支持可选 **FCM / APNs**，还原生支持零证书的 **`ntfy`（公网或自建）/ Gotify / 飞书 / Slack 个人通道**，让手机端即使锁屏离线也能毫秒级收到桌面触发的 5h 窗口恢复与防浪费提醒。

---

## 7. V1 交付范围、多 Agent 研发分工与验证策略

### 7.1 V1（首个可发布开源版本）交付范围
本项目为完整可运行、可测试、可直接推送 GitHub 的 V1 开源工程，包含：
1. **共享规则库（`packages/catalog`）**：完整收录 13 家主流 Agent（含全部子档位、价格、重置规则、Provenance 提示与官方设置页直达链接）+ JSON Schema 校验脚本。
2. **Flutter 四端客户端（`apps/client`）**：
   - **SDK 基线与四端构建矩阵** *（设计决策）*：`pubspec.yaml` 统一锁定 `environment: sdk: '>=3.3.0 <4.0.0'`，核心依赖保持精简且兼容 Dart 3.3 至最新 Flutter Stable；原生工程目录提供 macOS / Windows / iOS / Android 完整脚手架，GitHub Actions `ci.yml` 运行 `flutter analyze` + 全量 `flutter test`（纯 Dart 引擎 + Widget 测试），`release.yml` 负责四端构建产物的验证与打包（macOS `.dmg`、Windows `.zip`、Android `.apk`/`.aab`、iOS `--no-codesign` 验证包）。界面内置中英双语（`zh`/`en`）切换。
   - 完整实现 5 大核心页面：Radar 重置雷达首页（含桌面菜单栏/托盘精简模式）、Timeline 重置日历与 `.ics` 导出、Billing 订阅账单与 ROI 吃灰体检、Team 团队看板、Settings 与接入配置中心。
   - 完整实现核心引擎：5 类窗口重置时间计算（含闰年/月末/时区对齐）、加权 Pace & Runway 预测、双向提醒调度、ROI 利用率评分、本地持久化与增量同步客户端。
   - 完整实现桌面采集层：本地回环接收器（`127.0.0.1:47821` + Bearer 鉴权）、Claude Code `statusLine` Hook 生成与解析器、Codex CLI RPC 适配器、Antigravity CLI 适配器、官方 Admin/Billing API 适配器（GitHub Copilot / OpenAI Org / Anthropic Admin / Grok Build Teams）。
3. **TypeScript 同步与团队后端（`apps/server`）**：
   - 基于 Node 22 + Hono + SQLite（零外部依赖）的完整后端服务：无 SMTP 设备配对鉴权、个人跨端增量同步、团队空间创建/加入/脱敏汇总与只读能力令牌、服务端定时告警引擎（Slack/飞书/钉钉/Discord/通用 Webhook + 零证书 `ntfy`/Gotify 手机及时推送 + 可选 FCM/APNs 钩子）、内置只读团队 Web 看板（`/team-board`）与 `Dockerfile` / `docker-compose.yml`。
4. **Chrome / Edge MV3 被动采集扩展（`apps/extension`）**：
   - 支持授权访问 Claude / ChatGPT Codex / Grok Build / Gemini / Manus / Lovable 用量设置页时，一键或自动提取页面/响应中的百分比与重置时间，携带用户配对的本地 Token 仅发往 `127.0.0.1:47821`。
5. **文档与 GitHub 工程化**：
   - 将本次已核实完成的 3 份 2026 年 12 月调研报告（产品矩阵、技术获取路径、竞品分析）直接整理沉淀至 `docs/research/`，作为 `packages/catalog` 规则库的数据溯源。
   - 完整 CI 工作流（`.github/workflows/ci.yml` 与 `release.yml`）、双语 `README.md`、`CONTRIBUTING.md`、`LICENSE (MIT)`。

### 7.2 明确留待 V1.1 / 商店上架阶段（需用户个人开发者账号）
- Apple Developer Program 签名公证（macOS Notarization）、App Store / Google Play 商店提交与 Apple WidgetKit / Android Glance 桌面小组件原生扩展打包（V1 预留清晰的共享快照 JSON 通道与桥接接口）。
- 生产环境托管的 FCM/APNs 密钥配置（由自托管部署者或后续官方云服务通过环境变量注入）。

### 7.3 子 Agent 团队分工（实施阶段）
设计批准并产出实施计划后，将按职责拆分并行子 Agent 团队协同研发与交叉评审：
- **Agent 1（Catalog & Research 专家）**：构建 `packages/catalog` 规则库、Schema 校验测试，并沉淀三路调研文档。
- **Agent 2（Backend & Team Web 工程师）**：构建 `apps/server`（Hono + SQLite + 同步协议 + 团队聚合 + 多渠道 Webhook + 只读 Web 看板 + Docker + 集成测试）。
- **Agent 3（Flutter Core & Collector 工程师）**：构建 `apps/client` 核心算法引擎、SQLite 数据层、同步客户端与桌面端 CLI/API/回环采集器及单元测试。
- **Agent 4（Flutter UI & 跨端体验工程师）**：构建 Radar / Timeline / Billing / Team / Settings 界面、托盘/通知集成与 Widget 测试。
- **Agent 5（Browser Extension & DevOps/QA 工程师）**：构建 MV3 浏览器扩展、GitHub Actions CI/Release 流水线，执行端到端联调与代码审查。

### 7.4 显式留给实施者决定的细节（Left to the Builder）
- Flutter 状态管理具体库（如 `ChangeNotifier`/`ValueNotifier` 或 Riverpod/Provider，优先选择依赖轻量且完全兼容 Dart 3.3 的方案）。
- SQLite 具体封装方式（后端优先 Node 22 内置 `node:sqlite` 或 `better-sqlite3`；Flutter 端使用标准 `sqflite` / `sqflite_common_ffi`）。
- 视觉配色、深浅色主题 Token 与空状态插画细节（遵循清晰、低噪、高对比度的仪表盘美学）。
- 浏览器扩展 DOM/响应解析器的具体选择器容错降级策略。

