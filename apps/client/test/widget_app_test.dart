import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quotapulse_client/core/models/catalog_models.dart';
import 'package:quotapulse_client/core/models/subscription_models.dart';
import 'package:quotapulse_client/data/local_store.dart';
import 'package:quotapulse_client/data/sync_client.dart';
import 'package:quotapulse_client/l10n/app_strings.dart';
import 'package:quotapulse_client/main.dart';
import 'package:quotapulse_client/platform/widget_snapshot_bridge.dart';
import 'package:quotapulse_client/state/app_controller.dart';

ProviderCatalog _testCatalog() {
  return const ProviderCatalog(
    schemaVersion: '1.0.0',
    updatedAt: '2026-12-19',
    providers: <ProviderSpec>[
      ProviderSpec(
        id: 'claude',
        name: 'Claude / Claude Code',
        category: ProviderCategory.frontier,
        usageUrl: 'https://claude.ai/settings/usage',
        supportedSources: <Provenance>[
          Provenance.officialCli,
          Provenance.officialApi,
          Provenance.browserExt,
          Provenance.manualClock,
        ],
        tiers: <TierSpec>[
          TierSpec(
            id: 'pro',
            name: 'Pro',
            monthlyPriceUsd: 20,
            currency: 'USD',
            windows: <WindowRule>[
              WindowRule(
                windowKey: 'five_hour',
                windowType: WindowType.rollingFromFirstUse,
                durationHours: 5,
                unit: QuotaUnit.percent,
              ),
              WindowRule(
                windowKey: 'weekly',
                windowType: WindowType.fixedWeeklyAnchor,
                unit: QuotaUnit.percent,
              ),
            ],
          ),
        ],
      ),
      ProviderSpec(
        id: 'openai_codex',
        name: 'OpenAI ChatGPT / Codex',
        category: ProviderCategory.frontier,
        usageUrl: 'https://chatgpt.com/codex/settings/usage',
        supportedSources: <Provenance>[
          Provenance.officialCli,
          Provenance.manualClock,
        ],
        tiers: <TierSpec>[
          TierSpec(
            id: 'plus',
            name: 'Plus',
            monthlyPriceUsd: 20,
            currency: 'USD',
            windows: <WindowRule>[
              WindowRule(
                windowKey: 'five_hour',
                windowType: WindowType.rollingFromFirstUse,
                durationHours: 5,
                unit: QuotaUnit.percent,
              ),
              WindowRule(
                windowKey: 'weekly',
                windowType: WindowType.fixedWeeklyAnchor,
                unit: QuotaUnit.percent,
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

AppController _buildTestController({DateTime? now}) {
  final fixedNow = now ?? DateTime.utc(2026, 12, 19, 10, 0);
  return AppController(
    store: InMemoryQuotaStore(),
    catalog: _testCatalog(),
    clock: () => fixedNow,
    enableTicker: false,
    initialLocale: AppLocale.en,
  );
}

void main() {
  testWidgets(
    'initial render shows Radar empty state with demo seed and zh/en toggle',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _buildTestController();
      await tester.pumpWidget(QuotaPulseApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.text('Radar'), findsWidgets);
      expect(find.text('Load Demo Subscriptions'), findsOneWidget);
      expect(find.text('Add Subscription'), findsWidgets);

      // Toggle language EN -> ZH -> EN
      await tester.tap(find.byKey(const Key('locale_toggle_button')));
      await tester.pumpAndSettle();
      expect(find.text('雷达'), findsWidgets);
      expect(find.text('加载示例订阅'), findsOneWidget);

      await tester.tap(find.byKey(const Key('locale_toggle_button')));
      await tester.pumpAndSettle();
      expect(find.text('Radar'), findsWidgets);
      controller.dispose();
    },
  );

  testWidgets(
    'adding Claude Pro creates 5h + weekly cards with provenance badge and Start 5h Timer works',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _buildTestController();
      await tester.pumpWidget(QuotaPulseApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('add_subscription_button')).first);
      await tester.pumpAndSettle();

      // Default selection is Claude Pro; submit form.
      await tester.tap(find.byKey(const Key('confirm_add_subscription_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Claude'), findsWidgets);
      expect(find.text('5h Rolling'), findsOneWidget);
      expect(find.text('Weekly'), findsOneWidget);
      expect(find.text('Smart Clock'), findsWidgets);

      // Tap Start 5h Timer button and verify live countdown is active.
      final timerBtn = find.byKey(const Key('start_timer_button')).first;
      await tester.ensureVisible(timerBtn);
      await tester.tap(timerBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('5h 00m'), findsWidgets);
      expect(controller.trayBridge.latestSummary, isNotNull);
      expect(controller.widgetSnapshotBridge.latestSnapshot, isNotNull);
      controller.dispose();
    },
  );

  Future<void> verifyAllTabsWithoutOverflow(
    WidgetTester tester,
    Size viewport,
    bool expectRail,
  ) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _buildTestController();
    await tester.pumpWidget(QuotaPulseApp(controller: controller));
    await tester.pumpAndSettle();

    if (expectRail) {
      expect(find.byType(NavigationRail), findsOneWidget);
    } else {
      expect(find.byType(NavigationBar), findsOneWidget);
    }

    // Seed demo data so every screen renders rich cards & charts.
    await tester.tap(find.byKey(const Key('load_demo_button')));
    await tester.pumpAndSettle();
    final mainScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Stale'),
      250,
      scrollable: mainScrollable,
    );
    expect(find.text('Stale'), findsWidgets);
    expect(tester.takeException(), isNull);

    // Toggle desktop tray preview mode on Radar.
    await tester.tap(find.byKey(const Key('tray_preview_toggle')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('tray_preview_toggle')));
    await tester.pumpAndSettle();

    // Switch through Timeline, Billing, Team, Settings, and back to Radar.
    for (final label in <String>['Timeline', 'Billing', 'Team', 'Settings', 'Radar']) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    // Verify Timeline .ics export dialog.
    await tester.tap(find.text('Timeline').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export_ics_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('BEGIN:VCALENDAR'), findsOneWidget);
    await tester.tap(find.byKey(const Key('close_dialog_button')));
    await tester.pumpAndSettle();

    // Verify Settings Claude hook script dialog & pairing code dialog.
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    final settingsScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final hookBtn = find.byKey(const Key('claude_hook_script_button'));
    await tester.scrollUntilVisible(
      hookBtn,
      250,
      scrollable: settingsScrollable,
    );
    await tester.ensureVisible(hookBtn);
    await tester.pumpAndSettle();
    await tester.tap(hookBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('/ingest/statusline'), findsOneWidget);
    await tester.tap(find.byKey(const Key('close_dialog_button')));
    await tester.pumpAndSettle();

    final pairBtn = find.byKey(const Key('pairing_code_button'));
    await tester.scrollUntilVisible(
      pairBtn,
      -250,
      scrollable: settingsScrollable,
    );
    await tester.ensureVisible(pairBtn);
    await tester.pumpAndSettle();
    await tester.tap(pairBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pairing_code_display')), findsOneWidget);
    await tester.tap(find.byKey(const Key('close_dialog_button')));
    await tester.pumpAndSettle();

    // Verify light/dark theme toggle renders cleanly.
    await tester.tap(find.byKey(const Key('theme_toggle_button')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    controller.dispose();
  }

  testWidgets('all 5 tabs render cleanly on desktop 1280x800', (
    WidgetTester tester,
  ) async {
    await verifyAllTabsWithoutOverflow(tester, const Size(1280, 800), true);
  });

  testWidgets('all 5 tabs render cleanly on mobile 390x844', (
    WidgetTester tester,
  ) async {
    await verifyAllTabsWithoutOverflow(tester, const Size(390, 844), false);
  });

  testWidgets('quick usage calibration and real catalog asset loading work', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var currentClock = DateTime.utc(2026, 12, 19, 10, 0);
    final controller = AppController(
      store: InMemoryQuotaStore(),
      clock: () => currentClock,
      enableTicker: false,
    );
    await tester.pumpWidget(QuotaPulseApp(controller: controller));
    await tester.pumpAndSettle();

    // Real catalog from assets/catalog/providers.json should be loaded (13 providers).
    expect(controller.catalog.providers.length, 13);

    await tester.tap(find.byKey(const Key('add_subscription_button')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_add_subscription_button')));
    await tester.pumpAndSettle();

    // Advance clock 20 minutes and calibrate first window to 75%.
    currentClock = currentClock.add(const Duration(minutes: 20));
    final chip75 = find.text('75%').first;
    await tester.ensureVisible(chip75);
    await tester.tap(chip75);
    await tester.pumpAndSettle();

    expect(controller.windows.first.effectiveUsedPercent, 75.0);
    expect(controller.history.length, greaterThanOrEqualTo(3));
    controller.dispose();
  });

  testWidgets('add subscription sheet renders cleanly on mobile 390x844', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _buildTestController();
    await tester.pumpWidget(QuotaPulseApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('add_subscription_button')).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('confirm_add_subscription_button')));
    await tester.pumpAndSettle();
    expect(controller.subscriptions.length, 1);
    expect(tester.takeException(), isNull);
    controller.dispose();
  });

  testWidgets(
    'lowering Critical to 85% then raising Warning to 90% auto-lifts Critical without Slider assertion error',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _buildTestController();
      await tester.pumpWidget(QuotaPulseApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();

      controller.updateAlertSettings(criticalThresholdPercent: 85.0);
      await tester.pumpAndSettle();
      expect(controller.criticalThresholdPercent, 85.0);
      expect(tester.takeException(), isNull);

      controller.updateAlertSettings(warningThresholdPercent: 90.0);
      await tester.pumpAndSettle();
      expect(controller.warningThresholdPercent, 90.0);
      expect(controller.criticalThresholdPercent, greaterThanOrEqualTo(90.0));
      expect(tester.takeException(), isNull);

      // Even out-of-range warning (>90) clamps cleanly and keeps Sliders valid.
      controller.updateAlertSettings(warningThresholdPercent: 95.0);
      await tester.pumpAndSettle();
      expect(controller.warningThresholdPercent, 90.0);
      expect(controller.criticalThresholdPercent, greaterThanOrEqualTo(90.0));
      expect(tester.takeException(), isNull);

      controller.dispose();
    },
  );

  testWidgets(
    'disposing AppController while initialize() is in flight leaks no Timer and throws no FlutterError',
    (WidgetTester tester) async {
      final gate = Completer<void>();
      final slowStore = _DelayedLoadQuotaStore(gate.future);
      final controller = AppController(
        store: slowStore,
        catalog: _testCatalog(),
        clock: () => DateTime.utc(2026, 12, 19, 10, 0),
        enableTicker: true,
      );

      final initFuture = controller.initialize();
      controller.dispose();
      gate.complete();
      await initFuture;

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manual calibration records Provenance.manualClock and hides chips on fresh official windows',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _buildTestController();
      await controller.initialize();
      await controller.loadDemoSubscriptions();

      await tester.pumpWidget(QuotaPulseApp(controller: controller));
      await tester.pumpAndSettle();

      // In demo data, 3 windows are fresh officialCli/browserExt and only 1 (codex weekly) isStale.
      // Thus only 1 window renders quick-calibration chips (4 chips: 25%, 50%, 75%, 100%).
      expect(find.text('50%'), findsOneWidget);

      // Calibrating the stale browserExt window records Provenance.manualClock.
      await controller.calibrateWindowUsage('demo_openai_plus', 'weekly', 50.0);
      final updated = controller.windows.firstWhere(
        (w) => w.subscriptionId == 'demo_openai_plus' && w.windowKey == 'weekly',
      );
      expect(updated.provenance, Provenance.manualClock);
      expect(updated.usedPercent, 50.0);
      expect(updated.isStale, isFalse);

      // Attempting manual calibration on a fresh officialCli window must NOT mislabel it as officialCli.
      await controller.calibrateWindowUsage('demo_claude_pro', 'five_hour', 10.0);
      final claudeWin = controller.windows.firstWhere(
        (w) => w.subscriptionId == 'demo_claude_pro' && w.windowKey == 'five_hour',
      );
      expect(claudeWin.usedPercent, 72.0);
      expect(claudeWin.provenance, Provenance.officialCli);
      controller.dispose();
    },
  );

  test('adding same provider/tier across restarts preserves both subscriptions', () async {
    final sharedStore = InMemoryQuotaStore();
    final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);

    final first = AppController(
      store: sharedStore,
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
    );
    await first.initialize();
    final sub1 = await first.addSubscription(providerId: 'claude', tierId: 'pro');
    first.dispose();

    final second = AppController(
      store: sharedStore,
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
    );
    await second.initialize();
    final sub2 = await second.addSubscription(providerId: 'claude', tierId: 'pro');

    expect(sub2.id, isNot(equals(sub1.id)));
    expect(second.subscriptions.length, 2);
    expect((await second.generatePairingCode()).length, 6);
    second.dispose();
  });

  test('FileWidgetSnapshotBridge handles concurrent writes without temp-file collision', () async {
    final dir = await Directory.systemTemp.createTemp('qp_widget_bridge_');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    final targetPath = '${dir.path}/snapshot.json';
    final bridge = FileWidgetSnapshotBridge(targetPath);

    final futures = List<Future<void>>.generate(
      12,
      (int i) => bridge.writeSnapshot(
        WidgetSnapshotPayload(
          generatedAtUtc: DateTime.utc(2026, 12, 19, 10, i),
          entries: <WidgetSnapshotEntry>[
            WidgetSnapshotEntry(
              subscriptionId: 'sub_$i',
              displayName: 'Plan $i',
              windowKey: 'five_hour',
              usedPercent: i * 5.0,
              provenance: Provenance.manualClock.wireValue,
              isStale: false,
            ),
          ],
        ),
      ),
    );
    await Future.wait(futures);

    final raw = await File(targetPath).readAsString();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['schemaVersion'], '1.0');
    final leftoverTmps = dir
        .listSync()
        .where((e) => e.path.contains('.tmp.'))
        .toList();
    expect(leftoverTmps, isEmpty);
  });

  test('AppController.forDataDir persists subscriptions and loopbackToken across restarts', () async {
    final tmpDir = await Directory.systemTemp.createTemp('qp_ctrl_persist_');
    addTearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });
    final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);

    final first = AppController.forDataDir(
      tmpDir.path,
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
    );
    await first.initialize();
    final token1 = first.loopbackToken;
    expect(token1, isNotEmpty);
    final added = await first.addSubscription(
      providerId: 'claude',
      tierId: 'pro',
      customLabel: 'Persisted Claude',
    );
    first.dispose();

    final second = AppController.forDataDir(
      tmpDir.path,
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
    );
    await second.initialize();
    expect(second.loopbackToken, token1);
    expect(second.subscriptions, hasLength(1));
    expect(second.subscriptions.first.id, added.id);
    expect(second.subscriptions.first.customLabel, 'Persisted Claude');
    second.dispose();
  });

  test('AppController wires SyncClient for team, pairing, ntfy, and syncNow with offline fallback', () async {
    final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);
    final seenRequests = <String>[];
    final transport = CallbackHttpTransport((HttpTransportRequest req) async {
      seenRequests.add('${req.method} ${req.uri.path}');
      if (req.uri.path == '/v1/auth/register') {
        return HttpTransportResponse(
          statusCode: 201,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'userId': 'u_sync',
            'deviceId': 'd_sync',
            'accessToken': 'tok_sync_1',
          }),
        );
      }
      if (req.uri.path == '/v1/teams' && req.method == 'POST') {
        return HttpTransportResponse(
          statusCode: 201,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'workspaceId': 'ws_remote_1',
            'name': 'Remote Eng',
            'monthlyBudgetUsd': 750.0,
            'currency': 'USD',
            'inviteCode': 'qp_inv_remote',
            'readonlyToken': 'qp_ro_remote_tok',
            'role': 'admin',
          }),
        );
      }
      if (req.uri.path == '/v1/auth/pairing-code') {
        return HttpTransportResponse(
          statusCode: 201,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'code': '654321',
            'expiresAt': '2026-12-19T10:05:00.000Z',
          }),
        );
      }
      if (req.uri.path == '/v1/alerts/channels' && req.method == 'PUT') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{'channels': <dynamic>[]}),
        );
      }
      if (req.uri.path == '/v1/sync/push') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'accepted': 1,
            'rejected': 0,
            'rejections': <dynamic>[],
            'serverTime': '2026-12-19T10:00:00.000Z',
          }),
        );
      }
      if (req.uri.path == '/v1/sync/pull') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'subscriptions': <dynamic>[],
            'windows': <dynamic>[],
            'serverTime': '2026-12-19T10:00:01.000Z',
          }),
        );
      }
      return const HttpTransportResponse(
        statusCode: 404,
        headers: <String, String>{},
        body: '{"error":"not found"}',
      );
    });

    final online = AppController(
      store: InMemoryQuotaStore(),
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
      syncServerUrl: 'http://127.0.0.1:8787',
      httpTransport: transport,
    );
    await online.initialize();

    final ws = await online.createTeamWorkspace('Remote Eng', 750.0);
    expect(ws.id, 'ws_remote_1');
    expect(ws.inviteCode, 'qp_inv_remote');
    expect(ws.capabilityToken, 'qp_ro_remote_tok');

    final code = await online.generatePairingCode();
    expect(code, '654321');

    await online.updateNtfyConfig(enabled: true, topic: 'my-qp-topic');
    final syncRes = await online.syncNow();
    expect(syncRes, isNotNull);
    expect(syncRes!.push.accepted, 1);
    expect(online.syncStatusMessage, isNull);
    expect(seenRequests, <String>[
      'POST /v1/auth/register',
      'POST /v1/teams',
      'POST /v1/auth/pairing-code',
      'PUT /v1/alerts/channels',
      'POST /v1/sync/push',
      'GET /v1/sync/pull',
    ]);
    online.dispose();

    // Offline fallback when no syncServerUrl is configured
    final offline = AppController(
      store: InMemoryQuotaStore(),
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
    );
    await offline.initialize();
    final localWs = await offline.createTeamWorkspace('Local Team', 300.0);
    expect(localWs.name, 'Local Team');
    expect((await offline.generatePairingCode()).length, 6);
    await offline.updateNtfyConfig(enabled: true, topic: 'offline-topic');
    expect(await offline.syncNow(), isNull);
    expect(offline.syncStatusMessage, contains('Offline'));

    // Verify l10n pairing TTL (5m) and extension guide path (apps/extension/)
    expect(const AppStrings(AppLocale.en).pairingDialogHint, contains('5 minutes'));
    expect(const AppStrings(AppLocale.zh).pairingDialogHint, contains('5 分钟'));
    expect(const AppStrings(AppLocale.en).extensionGuideBody, contains('apps/extension/'));
    expect(const AppStrings(AppLocale.en).extensionGuideBody, isNot(contains('apps/extension/dist')));
    offline.dispose();
  });

  test('concurrent sync calls register only once and changing syncServerUrl clears prior token', () async {
    final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);
    var registerCount = 0;
    final registerGate = Completer<void>();
    final transport = CallbackHttpTransport((HttpTransportRequest req) async {
      if (req.uri.path == '/v1/auth/register') {
        registerCount += 1;
        await registerGate.future;
        return HttpTransportResponse(
          statusCode: 201,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'userId': 'u_conc',
            'deviceId': 'd_conc',
            'accessToken': 'tok_server_a',
          }),
        );
      }
      if (req.uri.path == '/v1/alerts/channels') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{'channels': <dynamic>[]}),
        );
      }
      if (req.uri.path == '/v1/sync/push') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'accepted': 0,
            'rejected': 0,
            'rejections': <dynamic>[],
            'serverTime': '2026-12-19T10:00:00.000Z',
          }),
        );
      }
      if (req.uri.path == '/v1/sync/pull') {
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{
            'subscriptions': <dynamic>[],
            'windows': <dynamic>[],
            'serverTime': '2026-12-19T10:00:01.000Z',
          }),
        );
      }
      return const HttpTransportResponse(
        statusCode: 404,
        headers: <String, String>{},
        body: '{"error":"not found"}',
      );
    });

    final controller = AppController(
      store: InMemoryQuotaStore(),
      catalog: _testCatalog(),
      clock: () => fixedNow,
      enableTicker: false,
      syncServerUrl: 'http://127.0.0.1:8787',
      httpTransport: transport,
    );
    await controller.initialize();

    final f1 = controller.syncNow();
    final f2 = controller.updateNtfyConfig(enabled: true, topic: 'conc-topic');
    registerGate.complete();
    await Future.wait<Object?>(<Future<Object?>>[f1, f2]);

    expect(registerCount, 1);
    expect(controller.syncAccessToken, 'tok_server_a');

    // Keeping the same URL preserves the token; switching URL clears it.
    controller.updateSyncServerUrl('http://127.0.0.1:8787');
    expect(controller.syncAccessToken, 'tok_server_a');

    controller.updateSyncServerUrl('https://sync-b.example.com');
    expect(controller.syncAccessToken, isNull);
    controller.dispose();
  });
}

class _DelayedLoadQuotaStore extends InMemoryQuotaStore {
  _DelayedLoadQuotaStore(this._gate);

  final Future<void> _gate;

  @override
  Future<List<Subscription>> listSubscriptions({
    bool includeDeleted = false,
  }) async {
    await _gate;
    return super.listSubscriptions(includeDeleted: includeDeleted);
  }
}
