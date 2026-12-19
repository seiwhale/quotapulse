import '../core/engine/pace_predictor.dart';
import '../core/engine/roi_analyzer.dart';
import '../core/models/catalog_models.dart';

enum AppLocale { en, zh }

class AppStrings {
  const AppStrings(this.locale);

  final AppLocale locale;

  bool get isZh => locale == AppLocale.zh;

  String t(String en, String zh) => isZh ? zh : en;

  String get appTitle => 'QuotaPulse';
  String get localeToggleLabel => isZh ? 'EN' : '中文';

  // Navigation
  String get navRadar => t('Radar', '雷达');
  String get navTimeline => t('Timeline', '时间轴');
  String get navBilling => t('Billing', '账单');
  String get navTeam => t('Team', '团队');
  String get navSettings => t('Settings', '设置');

  // Common actions
  String get addSubscription => t('Add Subscription', '添加订阅');
  String get loadDemo => t('Load Demo Subscriptions', '加载示例订阅');
  String get clearAll => t('Clear All', '清空');
  String get copy => t('Copy', '复制');
  String get copied => t('Copied to clipboard', '已复制到剪贴板');
  String get close => t('Close', '关闭');
  String get cancel => t('Cancel', '取消');
  String get save => t('Save', '保存');
  String get delete => t('Delete', '删除');
  String get trayPreview => t('Tray View', '托盘视图');
  String get fullView => t('Full View', '完整视图');

  // Radar
  String get radarEmptyTitle =>
      t('No AI subscriptions tracked yet', '尚未添加任何 AI 订阅');
  String get radarEmptySubtitle => t(
        'Track rolling 5-hour windows, weekly resets, burn pace, and avoid wasted credits.',
        '实时追踪 5 小时滚动窗口、周重置倒计时、消耗速率，防止额度浪费。',
      );
  String get nextResetLabel => t('Next Reset', '下次重置');
  String get antiWasteLabel => t('Anti-Waste Alert', '防浪费提醒');
  String get startFiveHourTimer => t('Start 5h Timer', '启动 5h 计时');
  String get startRollingTimer => t('Start Timer', '启动计时');
  String get quickCalibrate => t('Calibrate', '校准用量');
  String get staleBadge => t('Stale', '已过期');
  String get evenPaceHint => t('Tick = even-use pace', '竖线 = 均匀消耗进度');
  String get compactTrayHeader =>
      t('Desktop Menu-Bar Popover Preview', '桌面菜单栏托盘预览');

  String provenanceLabel(Provenance provenance) {
    switch (provenance) {
      case Provenance.officialCli:
        return t('Official CLI', '官方 CLI');
      case Provenance.officialApi:
        return t('Official API', '官方 API');
      case Provenance.browserExt:
        return t('Browser Ext', '浏览器扩展');
      case Provenance.manualClock:
        return t('Smart Clock', '智能计时');
    }
  }

  String windowLabel(String windowKey) {
    switch (windowKey) {
      case 'five_hour':
        return t('5h Rolling', '5 小时滚动');
      case 'weekly':
        return t('Weekly', '周额度');
      case 'daily':
        return t('Daily', '每日额度');
      case 'monthly':
        return t('Monthly', '月度额度');
      default:
        return windowKey.replaceAll('_', ' ');
    }
  }

  String paceLabel(PaceStatus status) {
    switch (status) {
      case PaceStatus.insufficientData:
        return t('Collecting', '采样中');
      case PaceStatus.underused:
        return t('Underused', '偏低');
      case PaceStatus.onTrack:
        return t('On Track', '正常节奏');
      case PaceStatus.fast:
        return t('Burning Fast', '消耗偏快');
      case PaceStatus.critical:
        return t('Critical Pace', '即将耗尽');
    }
  }

  String roiLabel(RoiLabel label) {
    switch (label) {
      case RoiLabel.idle:
        return t('Idle', '闲置');
      case RoiLabel.underutilized:
        return t('Underutilized', '未充分利用');
      case RoiLabel.optimal:
        return t('Optimal', '高效匹配');
      case RoiLabel.capped:
        return t('Frequently Capped', '频繁触顶');
    }
  }

  String formatCountdown(Duration remaining) {
    if (remaining.isNegative || remaining.inSeconds <= 0) {
      return t('Resetting now', '正在重置');
    }
    final days = remaining.inDays;
    final hours = remaining.inHours % 24;
    final minutes = remaining.inMinutes % 60;
    if (days > 0) {
      return isZh ? '$days天 $hours小时' : '${days}d ${hours}h';
    }
    if (hours > 0) {
      final mm = minutes.toString().padLeft(2, '0');
      return isZh ? '$hours小时 $mm分' : '${hours}h ${mm}m';
    }
    return isZh ? '$minutes分钟' : '${minutes}m';
  }

  // Add Subscription Sheet
  String get selectProvider => t('Provider', '服务商');
  String get selectTier => t('Plan Tier', '套餐等级');
  String get customLabelField => t('Custom Label (optional)', '自定义名称（可选）');
  String get monthlyPriceField => t('Monthly Price', '月费');
  String get currencyField => t('Currency', '币种');
  String get billingDayField => t('Billing Day (1-31)', '账单日 (1-31)');
  String get confirmAdd => t('Add to Radar', '添加到雷达');

  // Timeline
  String get timelineTitle => t('Reset & Renewal Timeline', '重置与续费时间轴');
  String get exportIcs => t('Export .ics', '导出 .ics 日历');
  String get icsPreviewTitle => t('iCalendar (.ics) Export', 'iCalendar (.ics) 导出');
  String get groupToday => t('Today', '今天');
  String get groupNext7Days => t('Next 7 Days', '未来 7 天');
  String get groupThisMonth => t('This Month', '本月');
  String get timelineEmpty => t('No upcoming reset events yet.', '暂无即将到来的重置事件。');
  String get eventReset => t('Quota Reset', '额度重置');
  String get eventRenewal => t('Billing Renewal', '账单续费');

  // Billing & ROI
  String get monthlySpend => t('Monthly Spend', '月度总支出');
  String get annualSpend => t('Annual Projection', '年度预估');
  String get spendByProvider => t('Spend by Provider', '各服务商支出占比');
  String get upcomingRenewals => t('Upcoming 7-Day Renewals', '未来 7 天续费');
  String get noUpcomingRenewals =>
      t('No renewals due in the next 7 days.', '未来 7 天内无到期续费。');
  String get roiSectionTitle => t('30-Day ROI & Recommendations', '30 天 ROI 与升降级建议');
  String get roiScoreLabel => t('ROI Score', 'ROI 评分');
  String get estimatedSavings => t('Est. Savings', '预计可省');
  String get capHits => t('Cap Hits', '触顶次数');

  // Team
  String get teamWorkspaceTitle => t('Team Workspace', '团队工作区');
  String get createTeam => t('Create Team', '创建团队');
  String get joinTeam => t('Join Team', '加入团队');
  String get teamNameField => t('Workspace Name', '工作区名称');
  String get teamBudgetField => t('Monthly Budget (USD)', '月度预算 (USD)');
  String get inviteCodeField => t('Invite Code', '邀请码');
  String get teamBudgetUsage => t('Aggregate Team Budget', '团队总预算使用率');
  String get teamMembersTitle => t('Member Seats', '成员席位');
  String get shareableSubsTitle =>
      t('Shareable Subscriptions (Opt-In)', '可共享订阅（手动开启）');
  String get teamBoardLink => t('Team Board Link', '团队看板链接');
  String get copyBoardLink => t('Copy /team-board Link', '复制 /team-board 链接');
  String get noTeamHint => t(
        'Create or join a team workspace to aggregate shared AI pool budgets without sharing personal prompts or credentials.',
        '创建或加入团队工作区，聚合共享 AI 额度池预算，绝不上传个人提示词或凭证。',
      );

  // Settings
  String get appearanceSection => t('Appearance & Language', '外观与语言');
  String get languageLabel => t('Display Language', '显示语言');
  String get darkThemeLabel => t('Dark Mode', '深色模式');
  String get alertsSection => t('Alerts & Quiet Hours', '提醒与勿扰时段');
  String get quietHoursLabel => t('Enable Quiet Hours', '启用勿扰时段');
  String get quietWindowLabel => t('Quiet Window', '勿扰时段');
  String get warningThresholdLabel => t('Warning Threshold', '警告阈值');
  String get criticalThresholdLabel => t('Critical Threshold', '严重阈值');
  String get syncSection => t('Multi-Device Sync', '多端同步');
  String get syncServerUrlLabel => t('Sync Server URL', '同步服务器地址');
  String get syncNowButton => t('Sync Now', '立即同步');
  String get pairingCodeButton => t('6-Digit Pairing Code', '6 位设备配对码');
  String get pairingDialogTitle => t('Device Pairing Code', '设备配对码');
  String get pairingDialogHint => t(
        'Enter this 6-digit code on another QuotaPulse device within 5 minutes to sync metadata & countdowns.',
        '在 5 分钟内于另一台 QuotaPulse 设备输入此 6 位配对码即可同步元数据与倒计时。',
      );
  String get ntfySection => t('Mobile Push (ntfy)', '移动端推送 (ntfy)');
  String get ntfyEnableLabel => t('Enable ntfy Push Alerts', '启用 ntfy 推送提醒');
  String get ntfyTopicLabel => t('ntfy Topic', 'ntfy 主题');
  String get loopbackSection =>
      t('Local Loopback Receiver & Collectors', '本地回环接收器与采集器');
  String get loopbackEndpointLabel => t('Loopback Endpoint', '回环监听地址');
  String get loopbackTokenLabel => t('Bearer Token', 'Bearer 令牌');
  String get loopbackStart => t('Start Receiver', '启动接收器');
  String get loopbackStop => t('Stop Receiver', '停止接收器');
  String get claudeHookButton =>
      t('Claude statusLine Hook Script', 'Claude statusLine 脚本');
  String get claudeHookTitle =>
      t('Claude Code statusLine Hook', 'Claude Code statusLine 钩子脚本');
  String get extensionGuideTitle =>
      t('Browser Extension (MV3) Setup', '浏览器扩展 (MV3) 配置指南');
  String get extensionGuideBody => t(
        '1. Load apps/extension/ as an unpacked MV3 extension in Chrome/Edge.\n'
        '2. Paste the Loopback Bearer Token above into the extension popup.\n'
        '3. Visit any supported provider usage page — quota snapshots sync locally to 127.0.0.1:47821 without reading cookies.',
        '1. 在 Chrome/Edge 中以未打包形式加载 apps/extension/ 扩展。\n'
        '2. 将上方回环 Bearer 令牌粘贴到扩展弹窗中。\n'
        '3. 打开任意支持的服务商额度页面，数据将直接推送到本地 127.0.0.1:47821，绝不读取 Cookie。',
      );
}
