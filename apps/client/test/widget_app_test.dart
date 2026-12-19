import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quotapulse_client/core/models/catalog_models.dart';
import 'package:quotapulse_client/data/local_store.dart';
import 'package:quotapulse_client/l10n/app_strings.dart';
import 'package:quotapulse_client/main.dart';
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
}
