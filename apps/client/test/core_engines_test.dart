import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quotapulse_client/core/engine/alert_scheduler.dart';
import 'package:quotapulse_client/core/engine/ics_exporter.dart';
import 'package:quotapulse_client/core/engine/pace_predictor.dart';
import 'package:quotapulse_client/core/engine/reset_calculator.dart';
import 'package:quotapulse_client/core/engine/roi_analyzer.dart';
import 'package:quotapulse_client/core/models/catalog_models.dart';
import 'package:quotapulse_client/core/models/subscription_models.dart';

void main() {
  group('CatalogModels & Sync Wire Serialization', () {
    test('deserializes all 13 real providers from assets/catalog/providers.json', () {
      final raw = File('assets/catalog/providers.json').readAsStringSync();
      final catalog = ProviderCatalog.fromJsonString(raw);

      expect(catalog.schemaVersion, '1.0.0');
      expect(catalog.providers.length, 13);

      final claude = catalog.findProvider('claude');
      expect(claude, isNotNull);
      final ultra = catalog.findTier('claude', 'ultra');
      expect(ultra?.waivedWindows, contains('five_hour'));

      final codexPlus = catalog.findTier('openai_codex', 'plus');
      expect(codexPlus?.windows.first.speedMultipliers.length, 2);

      final lovablePro = catalog.findTier('lovable', 'pro');
      final lovableWeekly = lovablePro!.windows.firstWhere((w) => w.windowKey == 'weekly_sim');
      final lovableMonthly = lovablePro.windows.firstWhere((w) => w.windowKey == 'monthly');
      expect(lovableWeekly.resetDayOfWeek, 1);
      expect(lovableMonthly.rolloverMonths, 1);

      final replitPro = catalog.findTier('replit', 'pro');
      expect(replitPro!.windows.first.rolloverMonths, 2);

      final devinEnt = catalog.findTier('devin', 'enterprise');
      expect(devinEnt!.monthlyPriceUsd, isNull);
    });

    test('Subscription, QuotaWindowState, and UsageSnapshotPoint match sync.ts JSON schema', () {
      final now = DateTime.utc(2026, 12, 19, 14, 30);
      final sub = Subscription(
        id: 'sub_1',
        providerId: 'claude',
        tierId: 'pro',
        customLabel: 'Work Claude',
        monthlyPrice: 20,
        currency: 'USD',
        billingDay: 31,
        weeklyResetAnchor: const WeeklyAnchor(dayOfWeek: 1, hour: 0, minute: 0, timezone: 'UTC'),
        sourceMode: SourceMode.autoDesktop,
        alertConfig: const AlertConfig(
          resetSoonMinutes: 15,
          quietHours: QuietHours(startHour: 23, endHour: 7, timezone: 'UTC'),
        ),
        updatedAt: now,
      );
      final subJson = jsonDecode(jsonEncode(sub.toJson())) as Map<String, dynamic>;
      expect(subJson['sourceMode'], 'auto_desktop');
      expect((subJson['weeklyResetAnchor'] as Map<String, dynamic>)['dayOfWeek'], 1);
      final subRoundTrip = Subscription.fromJson(subJson);
      expect(subRoundTrip.id, sub.id);
      expect(subRoundTrip.billingDay, 31);
      expect(subRoundTrip.alertConfig?.quietHours?.startHour, 23);

      final win = QuotaWindowState(
        subscriptionId: 'sub_1',
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 42.5,
        resetsAt: now.add(const Duration(hours: 3)),
        startedAt: now.subtract(const Duration(hours: 2)),
        provenance: Provenance.officialCli,
        capturedAt: now,
        isStale: false,
        rolloverMonths: 0,
      );
      final winJson = win.toJson();
      expect(winJson['provenance'], 'official_cli');
      expect(winJson['windowType'], 'rolling_from_first_use');
      expect(QuotaWindowState.fromJson(winJson).usedPercent, 42.5);

      final pt = UsageSnapshotPoint(
        subscriptionId: 'sub_1',
        windowKey: 'five_hour',
        usedPercent: 42.5,
        provenance: Provenance.officialCli,
        capturedAt: now,
      );
      expect(UsageSnapshotPoint.fromJson(pt.toJson()).provenance, Provenance.officialCli);
    });
  });

  group('ResetCalculator', () {
    test('rolling_from_first_use computes reset from startedAtUtc or nowUtc', () {
      const rule = WindowRule(
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        durationHours: 5,
        rolloverMonths: 0,
        unit: QuotaUnit.percent,
      );
      final started = DateTime.utc(2026, 12, 19, 10, 0);
      final now = DateTime.utc(2026, 12, 19, 12, 30);
      expect(
        ResetCalculator.nextResetAt(rule, now, startedAtUtc: started),
        DateTime.utc(2026, 12, 19, 15, 0),
      );
      expect(
        ResetCalculator.nextResetAt(rule, now),
        DateTime.utc(2026, 12, 19, 17, 30),
      );
      // Rollover past previous rolling cycle
      final later = DateTime.utc(2026, 12, 19, 16, 0);
      expect(
        ResetCalculator.nextResetAt(rule, later, startedAtUtc: started),
        DateTime.utc(2026, 12, 19, 20, 0),
      );
    });

    test('fixed_weekly_anchor maps JS weekday 0=Sun..6=Sat correctly', () {
      const mondayRule = WindowRule(
        windowKey: 'weekly_sim',
        windowType: WindowType.fixedWeeklyAnchor,
        resetDayOfWeek: 1,
        resetUtcHour: 0,
        rolloverMonths: 0,
        unit: QuotaUnit.credits,
      );
      // 2026-12-20 is Sunday (Dart weekday 7 -> JS 0)
      final sunday = DateTime.utc(2026, 12, 20, 10, 0);
      expect(
        ResetCalculator.nextResetAt(mondayRule, sunday),
        DateTime.utc(2026, 12, 21, 0, 0),
      );
      // Exact anchor time advances 7 days
      final mondayMidnight = DateTime.utc(2026, 12, 21, 0, 0);
      expect(
        ResetCalculator.nextResetAt(mondayRule, mondayMidnight),
        DateTime.utc(2026, 12, 28, 0, 0),
      );
      // Sunday anchor (0) evaluated on Saturday (2026-12-19)
      const sundayAnchor = WeeklyAnchor(dayOfWeek: 0, hour: 6, minute: 30, timezone: 'UTC');
      final saturday = DateTime.utc(2026, 12, 19, 23, 0);
      expect(
        ResetCalculator.nextResetAt(mondayRule, saturday, weeklyAnchor: sundayAnchor),
        DateTime.utc(2026, 12, 20, 6, 30),
      );
    });

    test('daily_utc and monthly_calendar_first advance across boundaries', () {
      const dailyRule = WindowRule(
        windowKey: 'daily',
        windowType: WindowType.dailyUtc,
        resetUtcHour: 0,
        rolloverMonths: 0,
        unit: QuotaUnit.credits,
      );
      expect(
        ResetCalculator.nextResetAt(dailyRule, DateTime.utc(2026, 12, 31, 15, 0)),
        DateTime.utc(2027, 1, 1, 0, 0),
      );

      const firstRule = WindowRule(
        windowKey: 'monthly',
        windowType: WindowType.monthlyCalendarFirst,
        resetUtcHour: 0,
        rolloverMonths: 0,
        unit: QuotaUnit.credits,
      );
      expect(
        ResetCalculator.nextResetAt(firstRule, DateTime.utc(2026, 12, 15, 8, 0)),
        DateTime.utc(2027, 1, 1, 0, 0),
      );
    });

    test('Review Focus #1: monthly_billing_day=31 clamps in Feb 2026, Feb 2028, Apr 2026 and rolls year cleanly', () {
      const rule = WindowRule(
        windowKey: 'monthly',
        windowType: WindowType.monthlyBillingDay,
        rolloverMonths: 0,
        unit: QuotaUnit.credits,
      );
      // Feb 2026 (28 days)
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 2, 10, 12, 0), billingDay: 31),
        DateTime.utc(2026, 2, 28, 0, 0),
      );
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 1, 31, 12, 0), billingDay: 31),
        DateTime.utc(2026, 2, 28, 0, 0),
      );
      // Feb 2028 (leap year, 29 days)
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2028, 2, 10, 12, 0), billingDay: 31),
        DateTime.utc(2028, 2, 29, 0, 0),
      );
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2028, 1, 31, 0, 0), billingDay: 31),
        DateTime.utc(2028, 2, 29, 0, 0),
      );
      // Apr 2026 (30 days)
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 4, 10, 12, 0), billingDay: 31),
        DateTime.utc(2026, 4, 30, 0, 0),
      );
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 3, 31, 0, 0), billingDay: 31),
        DateTime.utc(2026, 4, 30, 0, 0),
      );
      // Recovers day 31 in March and rolls Dec 31 -> Jan 31 next year
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 2, 28, 0, 0), billingDay: 31),
        DateTime.utc(2026, 3, 31, 0, 0),
      );
      expect(
        ResetCalculator.nextResetAt(rule, DateTime.utc(2026, 12, 31, 12, 0), billingDay: 31),
        DateTime.utc(2027, 1, 31, 0, 0),
      );
    });
  });

  group('PacePredictor', () {
    final start = DateTime.utc(2026, 12, 19, 10, 0);
    final reset = DateTime.utc(2026, 12, 19, 15, 0);
    final now = DateTime.utc(2026, 12, 19, 12, 0); // 2h into 5h window (40%)

    QuotaWindowState makeWindow(double usedPercent) => QuotaWindowState(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          windowType: WindowType.rollingFromFirstUse,
          usedPercent: usedPercent,
          startedAt: start,
          resetsAt: reset,
          provenance: Provenance.officialCli,
          capturedAt: now,
        );

    UsageSnapshotPoint makePoint(DateTime at, double used) => UsageSnapshotPoint(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          usedPercent: used,
          provenance: Provenance.officialCli,
          capturedAt: at,
        );

    test('skips prediction when fewer than 2 points or span < 15 minutes', () {
      final w = makeWindow(20);
      final onePoint = PacePredictor.predict(w, [makePoint(now, 20)], now);
      expect(onePoint.status, PaceStatus.insufficientData);
      expect(onePoint.burnRatePerHour, isNull);
      expect(onePoint.projectedEndUsagePercent, isNull);
      expect(onePoint.timeProgressPercent, closeTo(40.0, 0.01));

      final shortSpan = PacePredictor.predict(
        w,
        [
          makePoint(now.subtract(const Duration(minutes: 10)), 15),
          makePoint(now, 20),
        ],
        now,
      );
      expect(shortSpan.status, PaceStatus.insufficientData);
      expect(shortSpan.burnRatePerHour, isNull);
    });

    test('classifies underused, onTrack, fast, and critical with weighted burn rate', () {
      // Underused: 5%/hr -> 10 + 5*3 = 25%
      final under = PacePredictor.predict(
        makeWindow(10),
        [makePoint(start, 0), makePoint(now, 10)],
        now,
      );
      expect(under.status, PaceStatus.underused);
      expect(under.burnRatePerHour, closeTo(5.0, 0.01));
      expect(under.projectedEndUsagePercent, closeTo(25.0, 0.1));
      expect(under.projectedDepletionAt, isNull);

      // OnTrack: 18%/hr -> 36 + 18*3 = 90%
      final onTrack = PacePredictor.predict(
        makeWindow(36),
        [makePoint(start, 0), makePoint(now, 36)],
        now,
      );
      expect(onTrack.status, PaceStatus.onTrack);
      expect(onTrack.projectedDepletionAt, isNull);

      // Fast: 23%/hr -> 46 + 23*3 = 115%
      final fast = PacePredictor.predict(
        makeWindow(46),
        [makePoint(start, 0), makePoint(now, 46)],
        now,
      );
      expect(fast.status, PaceStatus.fast);
      expect(fast.projectedDepletionAt, isNotNull);
      expect(fast.projectedDepletionAt!.isBefore(reset), isTrue);

      // Critical: accelerating recent burn rate weighted higher than simple average
      // Hour 0->1: +10% (10%/hr), Hour 1->2: +40% (40%/hr) => simple avg 25%/hr, weighted > 25%/hr
      final accel = PacePredictor.predict(
        makeWindow(50),
        [
          makePoint(start, 0),
          makePoint(start.add(const Duration(hours: 1)), 10),
          makePoint(now, 50),
        ],
        now,
      );
      expect(accel.burnRatePerHour!, greaterThan(25.0));
      expect(accel.status, PaceStatus.critical);
      expect(accel.projectedDepletionAt, isNotNull);
    });
  });

  group('AlertScheduler (Review Focus #3)', () {
    final now = DateTime.utc(2026, 12, 19, 14, 0);
    final sub = Subscription(
      id: 'sub_1',
      providerId: 'lovable',
      tierId: 'pro',
      monthlyPrice: 25,
      updatedAt: now,
    );

    test('rolloverMonths > 0 suppresses all anti_waste alerts', () {
      final rolloverWindow = QuotaWindowState(
        subscriptionId: 'sub_1',
        windowKey: 'monthly',
        windowType: WindowType.monthlyBillingDay,
        usedPercent: 15, // 85% remaining!
        resetsAt: now.add(const Duration(hours: 1)),
        provenance: Provenance.browserExt,
        capturedAt: now,
        rolloverMonths: 1,
      );
      const forecast = PaceForecast(
        status: PaceStatus.underused,
        timeProgressPercent: 98,
      );
      final alerts = AlertScheduler.planAlerts(sub, rolloverWindow, forecast, now);
      expect(alerts.where((a) => a.type == AlertType.antiWaste), isEmpty);
      expect(alerts.where((a) => a.type == AlertType.resetSoon), isNotEmpty);

      // Contrast: rolloverMonths == 0 emits anti_waste
      final expiringWindow = rolloverWindow.copyWith(rolloverMonths: 0);
      final expiringAlerts = AlertScheduler.planAlerts(sub, expiringWindow, forecast, now);
      expect(expiringAlerts.where((a) => a.type == AlertType.antiWaste), hasLength(1));
    });

    test('isStale: true suppresses reset_soon, reset_done, threshold_high, pace_fast, anti_waste', () {
      final staleWindow = QuotaWindowState(
        subscriptionId: 'sub_1',
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 96,
        resetsAt: now.add(const Duration(minutes: 20)),
        provenance: Provenance.officialCli,
        capturedAt: now.subtract(const Duration(hours: 3)),
        isStale: true,
        rolloverMonths: 0,
      );
      const criticalForecast = PaceForecast(
        status: PaceStatus.critical,
        timeProgressPercent: 90,
        burnRatePerHour: 40,
        projectedEndUsagePercent: 140,
      );
      final alerts = AlertScheduler.planAlerts(sub, staleWindow, criticalForecast, now);
      expect(alerts, isEmpty);
    });

    test('QuietHours (midnight-crossing 23:00-07:00) defers non-critical alerts to end of quiet hours', () {
      const quiet = QuietHours(startHour: 23, endHour: 7, timezone: 'UTC');
      final lateNight = DateTime.utc(2026, 12, 19, 23, 30);
      final earlyMorning = DateTime.utc(2026, 12, 20, 3, 15);
      final expectedWake = DateTime.utc(2026, 12, 20, 7, 0);

      final warningWindow = QuotaWindowState(
        subscriptionId: 'sub_1',
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 85, // warning threshold (non-critical)
        resetsAt: lateNight.add(const Duration(hours: 1)), // 00:30 UTC (inside quiet hours)
        provenance: Provenance.officialCli,
        capturedAt: lateNight,
      );
      const fastForecast = PaceForecast(
        status: PaceStatus.fast,
        timeProgressPercent: 80,
        burnRatePerHour: 22,
        projectedEndUsagePercent: 112,
      );

      final nightAlerts = AlertScheduler.planAlerts(
        sub,
        warningWindow,
        fastForecast,
        lateNight,
        quietHours: quiet,
      );
      expect(nightAlerts, isNotEmpty);
      for (final alert in nightAlerts) {
        expect(alert.deferredByQuietHours, isTrue);
        expect(alert.scheduledAtUtc, expectedWake);
      }

      // Early morning (03:15 UTC) also defers to 07:00 same day
      final morningAlerts = AlertScheduler.planAlerts(
        sub,
        warningWindow.copyWith(resetsAt: earlyMorning.add(const Duration(hours: 1))),
        fastForecast,
        earlyMorning,
        quietHours: quiet,
      );
      for (final alert in morningAlerts) {
        expect(alert.deferredByQuietHours, isTrue);
        expect(alert.scheduledAtUtc, expectedWake);
      }

      // Critical alerts bypass QuietHours
      final criticalAlerts = AlertScheduler.planAlerts(
        sub,
        warningWindow.copyWith(usedPercent: 97),
        const PaceForecast(status: PaceStatus.critical, timeProgressPercent: 80),
        lateNight,
        quietHours: quiet,
      );
      final criticalTh = criticalAlerts.firstWhere((a) => a.type == AlertType.thresholdHigh);
      expect(criticalTh.severity, AlertSeverity.critical);
      expect(criticalTh.deferredByQuietHours, isFalse);
      expect(criticalTh.scheduledAtUtc, lateNight);
    });

    test('QuietHours supports same-day windows, UTC offset timezones, and muted subscriptions', () {
      // +08:00 timezone: 16:30 UTC is 00:30 local -> inside 23:00-07:00 -> wake 07:00 local = 23:00 UTC
      const tzQuiet = QuietHours(startHour: 23, endHour: 7, timezone: '+08:00');
      final utcTime = DateTime.utc(2026, 12, 19, 16, 30);
      final win = QuotaWindowState(
        subscriptionId: 'sub_1',
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        usedPercent: 85,
        resetsAt: utcTime.add(const Duration(hours: 2)),
        provenance: Provenance.officialCli,
        capturedAt: utcTime,
      );
      const onTrack = PaceForecast(status: PaceStatus.onTrack, timeProgressPercent: 60);
      final alerts = AlertScheduler.planAlerts(sub, win, onTrack, utcTime, quietHours: tzQuiet);
      final warning = alerts.firstWhere((a) => a.type == AlertType.thresholdHigh);
      expect(warning.deferredByQuietHours, isTrue);
      expect(warning.scheduledAtUtc, DateTime.utc(2026, 12, 19, 23, 0));

      // Muted subscription produces zero alerts
      final mutedSub = sub.copyWith(alertConfig: const AlertConfig(muted: true));
      expect(AlertScheduler.planAlerts(mutedSub, win, onTrack, utcTime), isEmpty);
    });
  });

  group('RoiAnalyzer', () {
    final now = DateTime.utc(2026, 12, 19, 12, 0);
    final sub = Subscription(
      id: 'sub_roi',
      providerId: 'claude',
      tierId: 'max',
      monthlyPrice: 100,
      updatedAt: now,
    );

    UsageSnapshotPoint snap(int daysAgo, double pct, {int hoursOffset = 0}) =>
        UsageSnapshotPoint(
          subscriptionId: 'sub_roi',
          windowKey: 'five_hour',
          usedPercent: pct,
          provenance: Provenance.officialCli,
          capturedAt: now.subtract(Duration(days: daysAgo, hours: hoursOffset)),
        );

    test('flags <25% peak usage as idle with positive downgrade savings', () {
      final report = RoiAnalyzer.analyze(
        sub,
        [snap(20, 12), snap(10, 18), snap(2, 22)],
        now,
      );
      expect(report.label, RoiLabel.idle);
      expect(report.score0to100, lessThan(25));
      expect(report.hitCapCount, 0);
      expect(report.estimatedMonthlySavingsUsd, greaterThan(0));
      expect(report.suggestedAction.toLowerCase(), contains('downgrad'));
    });

    test('flags >=6 cap hits as capped with upgrade hint and deduplicates burst snapshots', () {
      final history = <UsageSnapshotPoint>[
        // 6 distinct days hitting cap (day 1 has 2 bursty snapshots 10m apart -> still 1 episode)
        snap(25, 99),
        snap(20, 100),
        snap(15, 98),
        snap(10, 100),
        snap(5, 97),
        snap(1, 99),
        UsageSnapshotPoint(
          subscriptionId: 'sub_roi',
          windowKey: 'five_hour',
          usedPercent: 100,
          provenance: Provenance.officialCli,
          capturedAt: now.subtract(const Duration(days: 1)).add(const Duration(minutes: 10)),
        ),
      ];
      final report = RoiAnalyzer.analyze(sub, history, now);
      expect(report.label, RoiLabel.capped);
      expect(report.hitCapCount, 6);
      expect(report.estimatedMonthlySavingsUsd, 0);
      expect(report.suggestedAction.toLowerCase(), contains('upgrad'));
    });

    test('classifies healthy utilization as optimal', () {
      final report = RoiAnalyzer.analyze(
        sub,
        [snap(20, 65), snap(12, 78), snap(4, 82)],
        now,
      );
      expect(report.label, RoiLabel.optimal);
      expect(report.score0to100, greaterThanOrEqualTo(60));
      expect(report.estimatedMonthlySavingsUsd, 0);
    });
  });

  group('IcsExporter', () {
    test('emits valid RFC 5545 VCALENDAR/VEVENT with UTC timestamps and escaped text', () {
      final ics = IcsExporter.exportResetEvents(
        [
          ResetCalendarEntry(
            uid: 'claude-five_hour-20261219@quotapulse',
            summary: 'Claude Pro, 5h Reset; Window',
            description: 'Backslash \\ and\nnewline test',
            resetAtUtc: DateTime.utc(2026, 12, 19, 18, 0, 0),
            duration: const Duration(minutes: 15),
            url: 'https://claude.ai/settings/usage',
          ),
        ],
        dtStampUtc: DateTime.utc(2026, 12, 19, 12, 0, 0),
      );

      expect(ics, contains('\r\n'));
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      expect(ics.trimRight(), endsWith('END:VCALENDAR'));
      expect(ics, contains('VERSION:2.0\r\n'));
      expect(ics, contains('BEGIN:VEVENT\r\n'));
      expect(ics, contains('END:VEVENT\r\n'));
      expect(ics, contains('DTSTART:20261219T180000Z\r\n'));
      expect(ics, contains('DTEND:20261219T181500Z\r\n'));
      expect(ics, contains('DTSTAMP:20261219T120000Z\r\n'));
      expect(ics, contains(r'SUMMARY:Claude Pro\, 5h Reset\; Window'));
      expect(ics, contains(r'DESCRIPTION:Backslash \\ and\nnewline test'));
      expect(ics, contains('URL:https://claude.ai/settings/usage\r\n'));
    });

    test('folds lines longer than 75 octets with CRLF+SPACE per RFC 5545', () {
      final longSummary = 'Quota Reset Window ' * 8;
      final ics = IcsExporter.exportResetEvents(
        [
          ResetCalendarEntry(
            uid: 'fold-test@quotapulse',
            summary: longSummary,
            resetAtUtc: DateTime.utc(2026, 12, 19, 18, 0),
          ),
        ],
        dtStampUtc: DateTime.utc(2026, 12, 19, 12, 0),
      );
      expect(ics, contains('\r\n '));
      for (final rawLine in ics.split('\r\n')) {
        expect(utf8.encode(rawLine).length, lessThanOrEqualTo(75));
      }
    });
  });
}
