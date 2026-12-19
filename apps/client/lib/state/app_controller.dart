import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../collectors/claude_statusline_adapter.dart';
import '../collectors/loopback_server.dart';
import '../core/engine/alert_scheduler.dart';
import '../core/engine/ics_exporter.dart';
import '../core/engine/pace_predictor.dart';
import '../core/engine/reset_calculator.dart';
import '../core/engine/roi_analyzer.dart';
import '../core/models/catalog_models.dart';
import '../core/models/subscription_models.dart';
import '../data/local_store.dart';
import '../data/sync_client.dart';
import '../l10n/app_strings.dart';
import '../platform/notification_bridge.dart';
import '../platform/tray_bridge.dart';
import '../platform/widget_snapshot_bridge.dart';

enum TimelineEventKind { reset, renewal }

class TimelineEvent {
  const TimelineEvent({
    required this.id,
    required this.subscriptionId,
    required this.title,
    required this.subtitle,
    required this.atUtc,
    required this.kind,
    this.windowKey,
    this.amountLabel,
  });

  final String id;
  final String subscriptionId;
  final String title;
  final String subtitle;
  final DateTime atUtc;
  final TimelineEventKind kind;
  final String? windowKey;
  final String? amountLabel;
}

class TeamMemberSeat {
  const TeamMemberSeat({
    required this.name,
    required this.role,
    required this.sharedCount,
    required this.monthlyContributionUsd,
  });

  final String name;
  final String role;
  final int sharedCount;
  final double monthlyContributionUsd;
}

class TeamWorkspaceState {
  const TeamWorkspaceState({
    required this.id,
    required this.name,
    required this.monthlyBudgetUsd,
    required this.inviteCode,
    required this.capabilityToken,
    required this.members,
  });

  final String id;
  final String name;
  final double monthlyBudgetUsd;
  final String inviteCode;
  final String capabilityToken;
  final List<TeamMemberSeat> members;
}

class AppController extends ChangeNotifier {
  AppController({
    QuotaStore? store,
    ProviderCatalog? catalog,
    NotificationBridge? notificationBridge,
    TrayBridge? trayBridge,
    WidgetSnapshotBridge? widgetSnapshotBridge,
    DateTime Function()? clock,
    bool enableTicker = true,
    AppLocale initialLocale = AppLocale.en,
    ThemeMode initialThemeMode = ThemeMode.dark,
    String? loopbackToken,
    String? tokenFilePath,
    String syncServerUrl = '',
    String? syncAccessToken,
    SyncClient? syncClient,
    HttpTransport? httpTransport,
  })  : store = store ?? InMemoryQuotaStore(),
        _catalog = catalog,
        notificationBridge =
            notificationBridge ?? InMemoryNotificationBridge(),
        trayBridge = trayBridge ?? InMemoryTrayBridge(),
        widgetSnapshotBridge =
            widgetSnapshotBridge ?? InMemoryWidgetSnapshotBridge(),
        _clock = clock ?? (() => DateTime.now().toUtc()),
        _enableTicker = enableTicker,
        _locale = initialLocale,
        _themeMode = initialThemeMode,
        _tokenFilePath = tokenFilePath,
        _loopbackToken = loopbackToken ?? _generateRandomToken(24),
        _syncServerUrl =
            syncClient != null ? syncClient.baseUrl.toString() : syncServerUrl,
        _syncAccessToken = syncClient?.accessToken ?? syncAccessToken,
        _syncClient = syncClient,
        _ownsSyncClient = syncClient == null,
        _httpTransport = httpTransport;

  factory AppController.forDataDir(
    String dataDir, {
    ProviderCatalog? catalog,
    NotificationBridge? notificationBridge,
    TrayBridge? trayBridge,
    WidgetSnapshotBridge? widgetSnapshotBridge,
    DateTime Function()? clock,
    bool enableTicker = true,
    AppLocale initialLocale = AppLocale.en,
    ThemeMode initialThemeMode = ThemeMode.dark,
    String syncServerUrl = '',
    String? syncAccessToken,
    SyncClient? syncClient,
    HttpTransport? httpTransport,
  }) {
    final sep = Platform.pathSeparator;
    return AppController(
      store: JsonFileQuotaStore('$dataDir${sep}store.json'),
      tokenFilePath: '$dataDir${sep}loopback_token',
      catalog: catalog,
      notificationBridge: notificationBridge,
      trayBridge: trayBridge,
      widgetSnapshotBridge: widgetSnapshotBridge,
      clock: clock,
      enableTicker: enableTicker,
      initialLocale: initialLocale,
      initialThemeMode: initialThemeMode,
      syncServerUrl: syncServerUrl,
      syncAccessToken: syncAccessToken,
      syncClient: syncClient,
      httpTransport: httpTransport,
    );
  }

  static const Map<String, double> usdRates = <String, double>{
    'USD': 1.0,
    'CNY': 7.25,
    'EUR': 0.92,
    'JPY': 154.0,
  };

  final QuotaStore store;
  final NotificationBridge notificationBridge;
  final TrayBridge trayBridge;
  final WidgetSnapshotBridge widgetSnapshotBridge;
  final DateTime Function() _clock;
  final bool _enableTicker;

  ProviderCatalog? _catalog;
  bool _initialized = false;
  bool _disposed = false;
  Timer? _ticker;

  AppLocale _locale;
  ThemeMode _themeMode;
  bool _trayPreviewMode = false;

  List<Subscription> _subscriptions = const <Subscription>[];
  List<QuotaWindowState> _windows = const <QuotaWindowState>[];
  List<UsageSnapshotPoint> _history = const <UsageSnapshotPoint>[];

  // Alert & quiet-hours settings
  bool _quietHoursEnabled = true;
  int _quietStartHour = 23;
  int _quietEndHour = 7;
  double _warningThresholdPercent = 80.0;
  double _criticalThresholdPercent = 95.0;

  // Sync & push settings
  String _syncServerUrl;
  String? _syncAccessToken;
  SyncClient? _syncClient;
  bool _ownsSyncClient;
  Future<SyncClient?>? _syncInitFuture;
  final HttpTransport? _httpTransport;
  String? _syncStatusMessage;
  DateTime? _lastSyncAt;
  String? _lastPairingCode;
  int _pairedDeviceCount = 1;
  bool _ntfyEnabled = false;
  String _ntfyTopic = 'quotapulse-alerts';

  // Local loopback receiver
  final String? _tokenFilePath;
  String _loopbackToken;
  LoopbackReceiverServer? _loopbackServer;
  String? _loopbackError;

  // Team workspace
  TeamWorkspaceState? _teamWorkspace;

  DateTime get nowUtc => _clock().toUtc();
  bool get isInitialized => _initialized;
  ProviderCatalog get catalog =>
      _catalog ??
      const ProviderCatalog(
        schemaVersion: '1.0.0',
        updatedAt: '2026-12-19',
        providers: <ProviderSpec>[],
      );
  AppLocale get locale => _locale;
  AppStrings get strings => AppStrings(_locale);
  ThemeMode get themeMode => _themeMode;
  bool get trayPreviewMode => _trayPreviewMode;
  List<Subscription> get subscriptions => _subscriptions;
  List<QuotaWindowState> get windows => _windows;
  List<UsageSnapshotPoint> get history => _history;

  bool get quietHoursEnabled => _quietHoursEnabled;
  int get quietStartHour => _quietStartHour;
  int get quietEndHour => _quietEndHour;
  double get warningThresholdPercent => _warningThresholdPercent;
  double get criticalThresholdPercent => _criticalThresholdPercent;

  String get syncServerUrl => _syncServerUrl;
  String? get syncAccessToken => _syncAccessToken;
  String? get syncStatusMessage => _syncStatusMessage;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get hasConfiguredSyncServer {
    final uri = Uri.tryParse(_syncServerUrl.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  SyncClient get syncClient {
    final existing = _syncClient;
    if (existing != null) return existing;
    final raw = _syncServerUrl.trim().isEmpty
        ? 'http://127.0.0.1:8787'
        : _syncServerUrl.trim();
    _ownsSyncClient = true;
    return _syncClient = SyncClient(
      baseUrl: Uri.parse(raw),
      transport: _httpTransport,
      accessToken: _syncAccessToken,
    );
  }
  String? get lastPairingCode => _lastPairingCode;
  int get pairedDeviceCount => _pairedDeviceCount;
  bool get ntfyEnabled => _ntfyEnabled;
  String get ntfyTopic => _ntfyTopic;

  String get loopbackToken => _loopbackToken;
  bool get loopbackRunning => _loopbackServer?.isRunning ?? false;
  int get loopbackPort =>
      _loopbackServer?.port ?? LoopbackReceiverServer.defaultPort;
  String? get loopbackError => _loopbackError;
  TeamWorkspaceState? get teamWorkspace => _teamWorkspace;

  static final math.Random _secureRng = math.Random.secure();

  static String _generateRandomToken(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List<String>.generate(
      length,
      (_) => chars[_secureRng.nextInt(chars.length)],
    ).join();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    final tokenPath = _tokenFilePath;
    if (tokenPath != null && tokenPath.trim().isNotEmpty) {
      try {
        final loaded = await loadOrCreatePersistedToken(
          tokenPath,
          _loopbackToken,
        );
        if (_disposed) return;
        _loopbackToken = loaded;
      } catch (_) {
        // Fallback to in-memory random token if token file is unwritable.
      }
    }
    if (_catalog == null) {
      final raw =
          await rootBundle.loadString('assets/catalog/providers.json');
      if (_disposed) return;
      _catalog = ProviderCatalog.fromJsonString(raw);
    }
    await _reloadFromStore();
    if (_disposed) return;
    _initialized = true;
    if (_enableTicker && !_disposed) {
      _ticker?.cancel();
      _ticker = Timer.periodic(
        const Duration(seconds: 30),
        (_) {
          if (_disposed) {
            _ticker?.cancel();
            return;
          }
          unawaited(_refreshBridgesAndNotify());
        },
      );
    }
    await _refreshBridgesAndNotify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    if (_ownsSyncClient) {
      _syncClient?.close();
    }
    final server = _loopbackServer;
    _loopbackServer = null;
    if (server != null) {
      unawaited(server.stop(force: true));
    }
    super.dispose();
  }

  void toggleLocale() {
    if (_disposed) return;
    _locale = _locale == AppLocale.en ? AppLocale.zh : AppLocale.en;
    unawaited(_refreshBridgesAndNotify());
  }

  void setLocale(AppLocale value) {
    if (_disposed || _locale == value) return;
    _locale = value;
    unawaited(_refreshBridgesAndNotify());
  }

  void toggleThemeMode() {
    _themeMode =
        _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    _safeNotify();
  }

  void toggleTrayPreview() {
    _trayPreviewMode = !_trayPreviewMode;
    _safeNotify();
  }

  Future<Subscription> addSubscription({
    required String providerId,
    required String tierId,
    String? customLabel,
    double? monthlyPrice,
    String currency = 'USD',
    int? billingDay,
    WeeklyAnchor? weeklyResetAnchor,
    SourceMode sourceMode = SourceMode.manualClock,
  }) async {
    final now = nowUtc;
    final provider = catalog.findProvider(providerId);
    final tier = catalog.findTier(providerId, tierId);
    final id =
        'sub_${providerId}_${tierId}_${now.microsecondsSinceEpoch}_${_generateRandomToken(6)}';
    final effectivePrice = monthlyPrice ?? tier?.monthlyPriceUsd ?? 0.0;
    final effectiveLabel = (customLabel != null && customLabel.trim().isNotEmpty)
        ? customLabel.trim()
        : '${provider?.name ?? providerId} ${tier?.name ?? tierId}';

    final sub = Subscription(
      id: id,
      providerId: providerId,
      tierId: tierId,
      customLabel: effectiveLabel,
      monthlyPrice: effectivePrice,
      currency: currency,
      billingDay: billingDay ?? now.day,
      weeklyResetAnchor: weeklyResetAnchor,
      sourceMode: sourceMode,
      alertConfig: _defaultAlertConfig(),
      updatedAt: now,
    );
    await store.upsertSubscription(sub);

    final rules = tier?.windows ?? const <WindowRule>[];
    for (final rule in rules) {
      final isRolling = rule.windowType == WindowType.rollingFromFirstUse;
      final resetsAt = isRolling
          ? null
          : ResetCalculator.nextResetAt(
              rule,
              now,
              billingDay: sub.billingDay,
              weeklyAnchor: sub.weeklyResetAnchor,
            );
      final state = QuotaWindowState(
        subscriptionId: sub.id,
        windowKey: rule.windowKey,
        windowType: rule.windowType,
        usedPercent: 0.0,
        resetsAt: resetsAt,
        startedAt: isRolling ? null : _inferStart(rule, resetsAt),
        provenance: _provenanceForSource(sourceMode),
        capturedAt: now,
        rolloverMonths: rule.rolloverMonths,
      );
      await store.upsertWindow(state, nowUtc: now);
      await store.appendHistory(
        UsageSnapshotPoint(
          subscriptionId: sub.id,
          windowKey: rule.windowKey,
          usedPercent: 0.0,
          provenance: state.provenance,
          capturedAt: now,
        ),
      );
    }

    await _reloadFromStore();
    await _refreshBridgesAndNotify();
    return sub;
  }

  Future<void> removeSubscription(String id) async {
    await store.deleteSubscription(id, deletedAtUtc: nowUtc);
    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  Future<void> clearAllData() async {
    await store.clear();
    _teamWorkspace = null;
    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  Future<void> startRollingWindowTimer(
    String subscriptionId,
    String windowKey,
  ) async {
    final now = nowUtc;
    final sub = await store.getSubscription(subscriptionId);
    final existing = await store.getWindow(subscriptionId, windowKey);
    if (sub == null || existing == null) return;
    final tier = catalog.findTier(sub.providerId, sub.tierId);
    WindowRule rule = WindowRule(
      windowKey: windowKey,
      windowType: existing.windowType,
      durationHours: 5.0,
      unit: QuotaUnit.percent,
    );
    if (tier != null) {
      for (final w in tier.windows) {
        if (w.windowKey == windowKey) {
          rule = w;
          break;
        }
      }
    }
    final resetsAt = ResetCalculator.nextResetAt(
      rule,
      now,
      startedAtUtc: now,
      billingDay: sub.billingDay,
      weeklyAnchor: sub.weeklyResetAnchor,
    );
    final updated = existing.copyWith(
      startedAt: now,
      resetsAt: resetsAt,
      capturedAt: now,
      isStale: false,
      usedPercent: existing.usedPercent ?? 0.0,
    );
    await store.upsertWindow(updated, nowUtc: now);
    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  Future<void> calibrateWindowUsage(
    String subscriptionId,
    String windowKey,
    double usedPercent,
  ) async {
    if (_disposed) return;
    final now = nowUtc;
    final existing = await store.getWindow(subscriptionId, windowKey);
    if (_disposed || existing == null) return;
    final clamped = usedPercent.clamp(0.0, 100.0);
    final updated = existing.copyWith(
      usedPercent: clamped,
      provenance: Provenance.manualClock,
      capturedAt: now,
      isStale: false,
    );
    final winner = await store.upsertWindow(updated, nowUtc: now);
    if (_disposed) return;
    if (winner.provenance == Provenance.manualClock &&
        winner.capturedAt == now) {
      await store.appendHistory(
        UsageSnapshotPoint(
          subscriptionId: subscriptionId,
          windowKey: windowKey,
          usedPercent: clamped,
          provenance: Provenance.manualClock,
          capturedAt: now,
        ),
      );
    }
    if (_disposed) return;
    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  Future<void> loadDemoSubscriptions() async {
    if (_disposed) return;
    final now = nowUtc;
    await store.clear();

    // 1. Claude Pro (Official CLI, active 5h + weekly, fast pace)
    final claude = Subscription(
      id: 'demo_claude_pro',
      providerId: 'claude',
      tierId: 'pro',
      customLabel: 'Claude Pro (Work)',
      monthlyPrice: 20.0,
      currency: 'USD',
      billingDay: ((now.day + 2 - 1) % 28) + 1,
      sourceMode: SourceMode.autoDesktop,
      shareToTeamId: 'team_demo',
      alertConfig: _defaultAlertConfig(),
      updatedAt: now,
    );
    await store.upsertSubscription(claude);
    await store.upsertWindow(
      QuotaWindowState(
        subscriptionId: claude.id,
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 72.0,
        startedAt: now.subtract(const Duration(hours: 2, minutes: 30)),
        resetsAt: now.add(const Duration(hours: 2, minutes: 30)),
        provenance: Provenance.officialCli,
        capturedAt: now.subtract(const Duration(minutes: 4)),
      ),
      nowUtc: now,
    );
    await store.upsertWindow(
      QuotaWindowState(
        subscriptionId: claude.id,
        windowKey: 'weekly',
        windowType: WindowType.fixedWeeklyAnchor,
        usedPercent: 58.0,
        startedAt: now.subtract(const Duration(days: 4)),
        resetsAt: now.add(const Duration(days: 3)),
        provenance: Provenance.officialCli,
        capturedAt: now.subtract(const Duration(minutes: 4)),
      ),
      nowUtc: now,
    );
    for (var i = 0; i < 6; i++) {
      await store.appendHistory(
        UsageSnapshotPoint(
          subscriptionId: claude.id,
          windowKey: 'five_hour',
          usedPercent: 18.0 + i * 10.8,
          provenance: Provenance.officialCli,
          capturedAt: now.subtract(Duration(minutes: 150 - i * 28)),
        ),
      );
    }

    // 2. OpenAI Codex Plus (Browser Ext, anti-waste warning + Stale weekly)
    final codex = Subscription(
      id: 'demo_openai_plus',
      providerId: 'openai_codex',
      tierId: 'plus',
      customLabel: 'ChatGPT / Codex Plus',
      monthlyPrice: 145.0,
      currency: 'CNY',
      billingDay: ((now.day + 5 - 1) % 28) + 1,
      sourceMode: SourceMode.browserExt,
      shareToTeamId: 'team_demo',
      alertConfig: _defaultAlertConfig(),
      updatedAt: now,
    );
    await store.upsertSubscription(codex);
    await store.upsertWindow(
      QuotaWindowState(
        subscriptionId: codex.id,
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 28.0,
        startedAt: now.subtract(const Duration(hours: 3, minutes: 45)),
        resetsAt: now.add(const Duration(hours: 1, minutes: 15)),
        provenance: Provenance.browserExt,
        capturedAt: now.subtract(const Duration(minutes: 12)),
      ),
      nowUtc: now,
    );
    await store.upsertWindow(
      QuotaWindowState(
        subscriptionId: codex.id,
        windowKey: 'weekly',
        windowType: WindowType.fixedWeeklyAnchor,
        usedPercent: 18.0,
        startedAt: now.subtract(const Duration(days: 5)),
        resetsAt: now.add(const Duration(days: 2)),
        provenance: Provenance.browserExt,
        capturedAt: now.subtract(const Duration(hours: 5)),
        isStale: true,
      ),
      nowUtc: now,
    );
    await store.appendHistory(
      UsageSnapshotPoint(
        subscriptionId: codex.id,
        windowKey: 'five_hour',
        usedPercent: 12.0,
        provenance: Provenance.browserExt,
        capturedAt: now.subtract(const Duration(days: 10)),
      ),
    );
    await store.appendHistory(
      UsageSnapshotPoint(
        subscriptionId: codex.id,
        windowKey: 'five_hour',
        usedPercent: 20.0,
        provenance: Provenance.browserExt,
        capturedAt: now.subtract(const Duration(hours: 2)),
      ),
    );
    await store.appendHistory(
      UsageSnapshotPoint(
        subscriptionId: codex.id,
        windowKey: 'five_hour',
        usedPercent: 28.0,
        provenance: Provenance.browserExt,
        capturedAt: now.subtract(const Duration(minutes: 12)),
      ),
    );

    _teamWorkspace = const TeamWorkspaceState(
      id: 'team_demo',
      name: 'QuotaPulse Core Eng',
      monthlyBudgetUsd: 500.0,
      inviteCode: 'QP-8492',
      capabilityToken: 'cap_demo_board_v1',
      members: <TeamMemberSeat>[
        TeamMemberSeat(
          name: 'You (Owner)',
          role: 'owner',
          sharedCount: 2,
          monthlyContributionUsd: 40.0,
        ),
        TeamMemberSeat(
          name: 'Alex Chen',
          role: 'admin',
          sharedCount: 3,
          monthlyContributionUsd: 160.0,
        ),
        TeamMemberSeat(
          name: 'Maya Patel',
          role: 'member',
          sharedCount: 2,
          monthlyContributionUsd: 120.0,
        ),
      ],
    );

    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  // ---- Team Workspace ----

  Future<TeamWorkspaceState> createTeamWorkspace(
    String name,
    double monthlyBudgetUsd,
  ) async {
    final cleanName = name.trim().isEmpty ? 'AI Team' : name.trim();
    final budget = monthlyBudgetUsd > 0 ? monthlyBudgetUsd : 500.0;
    if (hasConfiguredSyncServer) {
      try {
        final client = await _ensureSyncClientReady();
        if (client != null) {
          final remote = await client.createTeam(
            name: cleanName,
            displayName: 'You (Owner)',
            monthlyBudgetUsd: budget,
          );
          final ws = TeamWorkspaceState(
            id: remote.workspaceId,
            name: remote.name,
            monthlyBudgetUsd: remote.monthlyBudgetUsd,
            inviteCode: remote.inviteCode,
            capabilityToken: remote.readonlyToken,
            members: <TeamMemberSeat>[
              TeamMemberSeat(
                name: 'You (Owner)',
                role: remote.role,
                sharedCount: sharedSubscriptionsCount,
                monthlyContributionUsd: sharedSubscriptionsMonthlyUsd,
              ),
            ],
          );
          if (_disposed) return ws;
          _teamWorkspace = ws;
          _syncStatusMessage = null;
          _safeNotify();
          return ws;
        }
      } catch (e) {
        _syncStatusMessage = 'Offline fallback (createTeam): $e';
      }
    } else {
      _syncStatusMessage = 'Offline mode (no sync server configured)';
    }

    _teamWorkspace = TeamWorkspaceState(
      id: 'team_${_generateRandomToken(6)}',
      name: cleanName,
      monthlyBudgetUsd: budget,
      inviteCode: 'QP-${(1000 + _secureRng.nextInt(9000))}',
      capabilityToken: 'cap_${_generateRandomToken(12)}',
      members: <TeamMemberSeat>[
        TeamMemberSeat(
          name: 'You (Owner)',
          role: 'owner',
          sharedCount: sharedSubscriptionsCount,
          monthlyContributionUsd: sharedSubscriptionsMonthlyUsd,
        ),
      ],
    );
    _safeNotify();
    return _teamWorkspace!;
  }

  Future<TeamWorkspaceState?> joinTeamWorkspace(String inviteCode) async {
    final trimmed = inviteCode.trim();
    if (trimmed.isEmpty) return null;
    if (hasConfiguredSyncServer) {
      try {
        final client = await _ensureSyncClientReady();
        if (client != null) {
          final remote = await client.joinTeam(
            inviteCode: trimmed,
            displayName: 'You (Member)',
          );
          if (_disposed) return _teamWorkspace;
          _teamWorkspace = TeamWorkspaceState(
            id: remote.workspaceId,
            name: remote.name,
            monthlyBudgetUsd: 0.0,
            inviteCode: trimmed,
            capabilityToken: 'cap_pending',
            members: <TeamMemberSeat>[
              TeamMemberSeat(
                name: remote.displayName,
                role: remote.role,
                sharedCount: sharedSubscriptionsCount,
                monthlyContributionUsd: sharedSubscriptionsMonthlyUsd,
              ),
            ],
          );
          _syncStatusMessage = null;
          _safeNotify();
          return _teamWorkspace;
        }
      } catch (e) {
        _syncStatusMessage = 'Offline fallback (joinTeam): $e';
      }
    } else {
      _syncStatusMessage = 'Offline mode (no sync server configured)';
    }

    final clean = trimmed.toUpperCase();
    _teamWorkspace = TeamWorkspaceState(
      id: 'team_joined_${clean.toLowerCase()}',
      name: 'Shared Workspace ($clean)',
      monthlyBudgetUsd: 600.0,
      inviteCode: clean,
      capabilityToken: 'cap_${_generateRandomToken(12)}',
      members: <TeamMemberSeat>[
        const TeamMemberSeat(
          name: 'Workspace Admin',
          role: 'owner',
          sharedCount: 3,
          monthlyContributionUsd: 240.0,
        ),
        TeamMemberSeat(
          name: 'You (Member)',
          role: 'member',
          sharedCount: sharedSubscriptionsCount,
          monthlyContributionUsd: sharedSubscriptionsMonthlyUsd,
        ),
      ],
    );
    _safeNotify();
    return _teamWorkspace;
  }

  Future<void> toggleShareToTeam(String subscriptionId, bool shared) async {
    if (_disposed) return;
    final sub = await store.getSubscription(subscriptionId);
    if (_disposed || sub == null) return;
    final teamId = shared ? (_teamWorkspace?.id ?? 'team_default') : null;
    final updated = Subscription(
      id: sub.id,
      providerId: sub.providerId,
      tierId: sub.tierId,
      customLabel: sub.customLabel,
      monthlyPrice: sub.monthlyPrice,
      currency: sub.currency,
      billingDay: sub.billingDay,
      weeklyResetAnchor: sub.weeklyResetAnchor,
      sourceMode: sub.sourceMode,
      shareToTeamId: teamId,
      alertConfig: sub.alertConfig,
      deleted: sub.deleted,
      updatedAt: nowUtc,
    );
    await store.upsertSubscription(updated);
    if (_disposed) return;
    await _reloadFromStore();
    if (_disposed) return;
    final ws = _teamWorkspace;
    if (ws != null) {
      final updatedMembers = ws.members.map((TeamMemberSeat m) {
        if (m.name.startsWith('You')) {
          return TeamMemberSeat(
            name: m.name,
            role: m.role,
            sharedCount: sharedSubscriptionsCount,
            monthlyContributionUsd: sharedSubscriptionsMonthlyUsd,
          );
        }
        return m;
      }).toList(growable: false);
      _teamWorkspace = TeamWorkspaceState(
        id: ws.id,
        name: ws.name,
        monthlyBudgetUsd: ws.monthlyBudgetUsd,
        inviteCode: ws.inviteCode,
        capabilityToken: ws.capabilityToken,
        members: updatedMembers,
      );
    }
    _safeNotify();
  }

  int get sharedSubscriptionsCount =>
      _subscriptions.where((s) => s.shareToTeamId != null).length;

  double get sharedSubscriptionsMonthlyUsd {
    var total = 0.0;
    for (final s in _subscriptions) {
      if (s.shareToTeamId != null) {
        total += toUsd(s.monthlyPrice ?? 0.0, s.currency);
      }
    }
    return total;
  }

  double get aggregateTeamSpendUsd {
    final ws = _teamWorkspace;
    if (ws == null) return 0.0;
    var peerSpend = 0.0;
    for (final m in ws.members) {
      if (!m.name.startsWith('You')) {
        peerSpend += m.monthlyContributionUsd;
      }
    }
    return peerSpend + sharedSubscriptionsMonthlyUsd;
  }

  String get teamBoardCapabilityUrl {
    final ws = _teamWorkspace;
    final rawBase = _syncServerUrl.trim().isEmpty
        ? 'https://sync.quotapulse.dev'
        : _syncServerUrl.trim();
    final base = rawBase.endsWith('/')
        ? rawBase.substring(0, rawBase.length - 1)
        : rawBase;
    final token = ws?.capabilityToken ?? 'cap_pending';
    return '$base/team-board?token=$token';
  }

  Future<SyncClient?> _ensureSyncClientReady() {
    if (!hasConfiguredSyncServer) return Future<SyncClient?>.value(null);
    final client = syncClient;
    if ((client.accessToken == null || client.accessToken!.isEmpty) &&
        _syncAccessToken != null &&
        _syncAccessToken!.isNotEmpty) {
      client.accessToken = _syncAccessToken;
    }
    if (client.accessToken != null && client.accessToken!.isNotEmpty) {
      return Future<SyncClient?>.value(client);
    }
    final inflight = _syncInitFuture;
    if (inflight != null) return inflight;

    final capturedUrl = _syncServerUrl;
    Future<SyncClient?>? created;
    created = _registerSyncClient(client, capturedUrl).whenComplete(() {
      if (identical(_syncInitFuture, created)) {
        _syncInitFuture = null;
      }
    });
    _syncInitFuture = created;
    return created;
  }

  Future<SyncClient?> _registerSyncClient(
    SyncClient client,
    String capturedUrl,
  ) async {
    final hostname = Platform.localHostname;
    final session = await client.register(
      deviceName: hostname.isEmpty ? 'QuotaPulse Device' : hostname,
      platform: Platform.operatingSystem,
    );
    if (_syncServerUrl == capturedUrl && identical(_syncClient, client)) {
      _syncAccessToken = session.accessToken;
    }
    return client;
  }

  // ---- Settings, Pairing & Loopback ----

  void updateAlertSettings({
    bool? quietHoursEnabled,
    int? quietStartHour,
    int? quietEndHour,
    double? warningThresholdPercent,
    double? criticalThresholdPercent,
  }) {
    if (_disposed) return;
    if (quietHoursEnabled != null) _quietHoursEnabled = quietHoursEnabled;
    if (quietStartHour != null) _quietStartHour = quietStartHour.clamp(0, 23);
    if (quietEndHour != null) _quietEndHour = quietEndHour.clamp(0, 23);
    if (warningThresholdPercent != null) {
      _warningThresholdPercent = warningThresholdPercent.clamp(50.0, 90.0);
    }
    if (criticalThresholdPercent != null) {
      _criticalThresholdPercent = criticalThresholdPercent.clamp(50.0, 100.0);
    }
    _criticalThresholdPercent =
        math.max(_criticalThresholdPercent, _warningThresholdPercent)
            .clamp(_warningThresholdPercent, 100.0);
    unawaited(_refreshBridgesAndNotify());
  }

  void updateSyncServerUrl(String url) {
    final trimmed = url.trim();
    final changed = trimmed != _syncServerUrl;
    _syncServerUrl = trimmed;
    if (changed) {
      _syncAccessToken = null;
      _syncInitFuture = null;
    }
    if (_ownsSyncClient) {
      _syncClient?.close();
    }
    _syncClient = null;
    _ownsSyncClient = true;
    _syncStatusMessage =
        trimmed.isEmpty ? 'Offline mode (no sync server configured)' : null;
    _safeNotify();
  }

  Future<String> generatePairingCode() async {
    if (hasConfiguredSyncServer) {
      try {
        final client = await _ensureSyncClientReady();
        if (client != null) {
          final res = await client.createPairingCode();
          if (_disposed) return res.code;
          _lastPairingCode = res.code;
          _syncStatusMessage = null;
          _safeNotify();
          return res.code;
        }
      } catch (e) {
        _syncStatusMessage = 'Offline fallback (pairing): $e';
      }
    } else {
      _syncStatusMessage = 'Offline mode (no sync server configured)';
    }
    final code = (100000 + _secureRng.nextInt(900000)).toString();
    _lastPairingCode = code;
    _safeNotify();
    return code;
  }

  void simulateDevicePaired(String code) {
    if (code.trim().length == 6) {
      _pairedDeviceCount += 1;
      _safeNotify();
    }
  }

  Future<void> updateNtfyConfig({bool? enabled, String? topic}) async {
    if (enabled != null) _ntfyEnabled = enabled;
    if (topic != null && topic.trim().isNotEmpty) _ntfyTopic = topic.trim();
    _safeNotify();
    if (!hasConfiguredSyncServer) {
      _syncStatusMessage = 'Offline mode (no sync server configured)';
      _safeNotify();
      return;
    }
    try {
      final client = await _ensureSyncClientReady();
      if (client == null) return;
      await client.putAlertChannels(<AlertChannelConfig>[
        AlertChannelConfig(
          type: 'ntfy',
          name: 'QuotaPulse ntfy',
          url: 'https://ntfy.sh/$_ntfyTopic',
          topic: _ntfyTopic,
          enabled: _ntfyEnabled,
        ),
      ]);
      if (_disposed) return;
      _syncStatusMessage = null;
      _safeNotify();
    } catch (e) {
      if (_disposed) return;
      _syncStatusMessage = 'Offline fallback (alerts): $e';
      _safeNotify();
    }
  }

  Future<SyncRoundTripResult?> syncNow() async {
    if (_disposed) return null;
    if (!hasConfiguredSyncServer) {
      _syncStatusMessage = 'Offline mode (no sync server configured)';
      _safeNotify();
      return null;
    }
    try {
      final client = await _ensureSyncClientReady();
      if (client == null || _disposed) return null;
      final subs = await store.listSubscriptions(includeDeleted: true);
      final wins = await store.listWindows();
      final hist = await store.listHistory();
      final since = await store.getSyncCursor();
      final result = await client.pushAndPull(
        subscriptions: subs,
        windows: wins,
        history: hist,
        since: since,
      );
      if (_disposed) return result;
      final now = nowUtc;
      for (final sub in result.pull.subscriptions) {
        await store.upsertSubscription(sub);
      }
      for (final win in result.pull.windows) {
        final enriched = await _withPreservedRollover(win);
        await store.upsertWindow(enriched, nowUtc: now);
      }
      await store.setSyncCursor(result.pull.serverTime.toUtc().toIso8601String());
      _lastSyncAt = result.pull.serverTime.toUtc();
      _syncStatusMessage = null;
      await _reloadFromStore();
      await _refreshBridgesAndNotify();
      return result;
    } catch (e) {
      if (_disposed) return null;
      _syncStatusMessage = 'Sync failed: $e';
      _safeNotify();
      return null;
    }
  }

  Future<void> toggleLoopbackServer({
    int port = LoopbackReceiverServer.defaultPort,
  }) async {
    if (_disposed) return;
    _loopbackError = null;
    if (loopbackRunning) {
      await _loopbackServer?.stop(force: true);
      _loopbackServer = null;
      _safeNotify();
      return;
    }
    final server = LoopbackReceiverServer(
      bearerToken: _loopbackToken,
      port: port,
      onSnapshots: _ingestSnapshots,
      nowUtc: _clock,
      resolveSubscriptionId: (String providerId) {
        for (final s in _subscriptions) {
          if (s.providerId == providerId) return s.id;
        }
        return '${providerId}_default';
      },
    );
    try {
      await server.start();
      if (_disposed) {
        unawaited(server.stop(force: true));
        return;
      }
      _loopbackServer = server;
    } catch (e) {
      _loopbackError = e.toString();
    }
    _safeNotify();
  }

  String generateClaudeHookScript() {
    String subId = 'claude_default';
    for (final s in _subscriptions) {
      if (s.providerId == 'claude') {
        subId = s.id;
        break;
      }
    }
    return ClaudeStatusLineAdapter.generateHookScript(
      port: loopbackPort,
      bearerToken: _loopbackToken,
      subscriptionId: subId,
    );
  }

  // ---- Analytics & Computed Views ----

  List<QuotaWindowState> windowsFor(String subscriptionId) {
    return _windows
        .where((w) => w.subscriptionId == subscriptionId)
        .toList(growable: false);
  }

  PaceForecast forecastFor(QuotaWindowState window) {
    return PacePredictor.predict(window, _history, nowUtc);
  }

  List<ScheduledAlert> alertsFor(Subscription sub, QuotaWindowState window) {
    final forecast = forecastFor(window);
    final quiet = _quietHoursEnabled
        ? QuietHours(startHour: _quietStartHour, endHour: _quietEndHour)
        : null;
    final subWithConfig = sub.copyWith(alertConfig: _defaultAlertConfig());
    return AlertScheduler.planAlerts(
      subWithConfig,
      window,
      forecast,
      nowUtc,
      quietHours: quiet,
    );
  }

  List<ScheduledAlert> get allAlerts {
    final result = <ScheduledAlert>[];
    for (final sub in _subscriptions) {
      for (final win in windowsFor(sub.id)) {
        result.addAll(alertsFor(sub, win));
      }
    }
    result.sort((a, b) => a.scheduledAtUtc.compareTo(b.scheduledAtUtc));
    return result;
  }

  RoiReport roiFor(Subscription sub) {
    return RoiAnalyzer.analyze(sub, _history, nowUtc);
  }

  static double toUsd(double amount, String currency) {
    final rate = usdRates[currency.toUpperCase()] ?? 1.0;
    return rate > 0 ? amount / rate : amount;
  }

  Map<String, double> get monthlySpendByCurrency {
    final totals = <String, double>{};
    for (final sub in _subscriptions) {
      final price = sub.monthlyPrice ?? 0.0;
      if (price <= 0) continue;
      totals[sub.currency] = (totals[sub.currency] ?? 0.0) + price;
    }
    return totals;
  }

  double get totalMonthlySpendUsd {
    var total = 0.0;
    for (final sub in _subscriptions) {
      total += toUsd(sub.monthlyPrice ?? 0.0, sub.currency);
    }
    return total;
  }

  Map<String, double> get spendByProviderUsd {
    final map = <String, double>{};
    for (final sub in _subscriptions) {
      final usd = toUsd(sub.monthlyPrice ?? 0.0, sub.currency);
      if (usd <= 0) continue;
      final providerName =
          catalog.findProvider(sub.providerId)?.name ?? sub.providerId;
      map[providerName] = (map[providerName] ?? 0.0) + usd;
    }
    return map;
  }

  List<TimelineEvent> get timelineEvents {
    final now = nowUtc;
    final events = <TimelineEvent>[];
    final s = strings;
    for (final sub in _subscriptions) {
      for (final win in windowsFor(sub.id)) {
        final resetsAt = win.resetsAt;
        if (resetsAt != null && resetsAt.isAfter(now)) {
          events.add(
            TimelineEvent(
              id: 'reset:${sub.id}:${win.windowKey}',
              subscriptionId: sub.id,
              title: '${sub.displayName} · ${s.windowLabel(win.windowKey)}',
              subtitle: s.eventReset,
              atUtc: resetsAt,
              kind: TimelineEventKind.reset,
              windowKey: win.windowKey,
            ),
          );
        }
      }
      if (sub.billingDay != null && (sub.monthlyPrice ?? 0.0) > 0) {
        final renewalAt = ResetCalculator.nextResetAt(
          const WindowRule(
            windowKey: 'monthly',
            windowType: WindowType.monthlyBillingDay,
            unit: QuotaUnit.usd,
          ),
          now,
          billingDay: sub.billingDay,
        );
        events.add(
          TimelineEvent(
            id: 'renewal:${sub.id}',
            subscriptionId: sub.id,
            title: sub.displayName,
            subtitle: s.eventRenewal,
            atUtc: renewalAt,
            kind: TimelineEventKind.renewal,
            amountLabel:
                '${sub.currency} ${sub.monthlyPrice!.toStringAsFixed(2)}',
          ),
        );
      }
    }
    events.sort((a, b) => a.atUtc.compareTo(b.atUtc));
    return events;
  }

  String exportIcs() {
    final entries = <ResetCalendarEntry>[];
    for (final event in timelineEvents) {
      final sub = _subscriptions.where((s) => s.id == event.subscriptionId);
      final providerUrl = sub.isNotEmpty
          ? catalog.findProvider(sub.first.providerId)?.usageUrl
          : null;
      entries.add(
        ResetCalendarEntry(
          uid: '${event.id}@quotapulse.dev',
          summary: '${event.title} (${event.subtitle})',
          resetAtUtc: event.atUtc,
          description: event.amountLabel ?? 'QuotaPulse scheduled event',
          url: providerUrl,
        ),
      );
    }
    return IcsExporter.exportResetEvents(entries, dtStampUtc: nowUtc);
  }

  // ---- Internal Helpers ----

  AlertConfig _defaultAlertConfig() {
    return AlertConfig(
      thresholdWarningPercent: _warningThresholdPercent,
      thresholdCriticalPercent: _criticalThresholdPercent,
      quietHours: _quietHoursEnabled
          ? QuietHours(startHour: _quietStartHour, endHour: _quietEndHour)
          : null,
    );
  }

  Provenance _provenanceForSource(SourceMode mode) {
    switch (mode) {
      case SourceMode.autoDesktop:
        return Provenance.officialCli;
      case SourceMode.officialApi:
        return Provenance.officialApi;
      case SourceMode.browserExt:
        return Provenance.browserExt;
      case SourceMode.manualClock:
        return Provenance.manualClock;
    }
  }

  DateTime? _inferStart(WindowRule rule, DateTime? resetsAt) {
    if (resetsAt == null) return null;
    switch (rule.windowType) {
      case WindowType.rollingFromFirstUse:
        return resetsAt.subtract(
          Duration(hours: (rule.durationHours ?? 5).round()),
        );
      case WindowType.dailyUtc:
        return resetsAt.subtract(const Duration(hours: 24));
      case WindowType.fixedWeeklyAnchor:
        return resetsAt.subtract(const Duration(days: 7));
      case WindowType.monthlyCalendarFirst:
      case WindowType.monthlyBillingDay:
        return resetsAt.subtract(const Duration(days: 30));
    }
  }

  Future<QuotaWindowState> _withPreservedRollover(
    QuotaWindowState incoming,
  ) async {
    if (incoming.rolloverMonths > 0) return incoming;
    final existing =
        await store.getWindow(incoming.subscriptionId, incoming.windowKey);
    if (existing != null && existing.rolloverMonths > 0) {
      return incoming.copyWith(rolloverMonths: existing.rolloverMonths);
    }
    final sub = await store.getSubscription(incoming.subscriptionId);
    if (sub != null) {
      final tier = catalog.findTier(sub.providerId, sub.tierId);
      if (tier != null) {
        for (final rule in tier.windows) {
          if (rule.windowKey == incoming.windowKey && rule.rolloverMonths > 0) {
            return incoming.copyWith(rolloverMonths: rule.rolloverMonths);
          }
        }
      }
    }
    return incoming;
  }

  Future<void> _ingestSnapshots(List<QuotaWindowState> incoming) async {
    if (_disposed) return;
    final now = nowUtc;
    for (final raw in incoming) {
      if (_disposed) return;
      final w = await _withPreservedRollover(raw);
      if (_disposed) return;
      await store.upsertWindow(w, nowUtc: now);
      if (w.effectiveUsedPercent != null) {
        await store.appendHistory(
          UsageSnapshotPoint(
            subscriptionId: w.subscriptionId,
            windowKey: w.windowKey,
            usedPercent: w.effectiveUsedPercent,
            usedCredits: w.usedCredits,
            provenance: w.provenance,
            capturedAt: w.capturedAt,
          ),
        );
      }
    }
    if (_disposed) return;
    await _reloadFromStore();
    await _refreshBridgesAndNotify();
  }

  Future<void> _reloadFromStore() async {
    if (_disposed) return;
    _subscriptions = await store.listSubscriptions();
    if (_disposed) return;
    _windows = await store.listWindows();
    if (_disposed) return;
    _history = await store.listHistory();
  }

  Future<void> _refreshBridgesAndNotify() async {
    if (_disposed) return;
    final now = nowUtc;
    final alerts = allAlerts;
    await notificationBridge.scheduleAlerts(alerts);
    if (_disposed) return;

    DateTime? soonest;
    String? soonestName;
    for (final sub in _subscriptions) {
      for (final win in windowsFor(sub.id)) {
        final r = win.resetsAt;
        if (r != null && r.isAfter(now)) {
          if (soonest == null || r.isBefore(soonest)) {
            soonest = r;
            soonestName = sub.displayName;
          }
        }
      }
    }

    final nextLabel = soonest == null
        ? null
        : '${soonestName ?? ''} · ${strings.formatCountdown(soonest.difference(now))}';
    final antiWaste = alerts.where((a) => a.type == AlertType.antiWaste);
    await trayBridge.updateSummary(
      TraySummary(
        title: soonest == null
            ? 'QP'
            : 'QP ${strings.formatCountdown(soonest.difference(now))}',
        tooltip: nextLabel ?? 'QuotaPulse',
        activeCount: _subscriptions.length,
        nextResetLabel: nextLabel,
        urgentLabel: antiWaste.isNotEmpty ? antiWaste.first.title : null,
      ),
    );
    if (_disposed) return;

    final snapshotEntries = <WidgetSnapshotEntry>[];
    for (final sub in _subscriptions) {
      for (final win in windowsFor(sub.id)) {
        snapshotEntries.add(
          WidgetSnapshotEntry(
            subscriptionId: sub.id,
            displayName: sub.displayName,
            windowKey: win.windowKey,
            usedPercent: win.effectiveUsedPercent,
            resetsAtUtc: win.resetsAt,
            provenance: win.provenance.wireValue,
            isStale: win.isStale,
          ),
        );
      }
    }
    await widgetSnapshotBridge.writeSnapshot(
      WidgetSnapshotPayload(generatedAtUtc: now, entries: snapshotEntries),
    );
    _safeNotify();
  }
}
