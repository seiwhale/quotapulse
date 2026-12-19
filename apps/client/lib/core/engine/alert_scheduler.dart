import '../models/subscription_models.dart';
import 'pace_predictor.dart';
import 'reset_calculator.dart';

enum AlertType {
  resetSoon('reset_soon'),
  resetDone('reset_done'),
  antiWaste('anti_waste'),
  thresholdHigh('threshold_high'),
  paceFast('pace_fast');

  const AlertType(this.wireValue);

  final String wireValue;
}

enum AlertSeverity {
  info,
  warning,
  critical,
}

class ScheduledAlert {
  const ScheduledAlert({
    required this.id,
    required this.subscriptionId,
    required this.windowKey,
    required this.type,
    required this.severity,
    required this.scheduledAtUtc,
    required this.title,
    required this.body,
    this.deferredByQuietHours = false,
  });

  final String id;
  final String subscriptionId;
  final String windowKey;
  final AlertType type;
  final AlertSeverity severity;
  final DateTime scheduledAtUtc;
  final String title;
  final String body;
  final bool deferredByQuietHours;
}

class AlertScheduler {
  const AlertScheduler._();

  static List<ScheduledAlert> planAlerts(
    Subscription sub,
    QuotaWindowState window,
    PaceForecast forecast,
    DateTime nowUtc, {
    QuietHours? quietHours,
  }) {
    final config = sub.alertConfig ?? const AlertConfig();
    if (sub.deleted || config.muted) {
      return const <ScheduledAlert>[];
    }
    // Review Focus #3: stale telemetry suppresses all quota alerts.
    if (window.isStale) {
      return const <ScheduledAlert>[];
    }

    final now = nowUtc.toUtc();
    final resetsAt = window.resetsAt?.toUtc();
    final used = window.effectiveUsedPercent;
    final activeQuiet = quietHours ?? config.quietHours;
    final candidates = <ScheduledAlert>[];

    if (resetsAt != null && resetsAt.isAfter(now)) {
      if (config.resetSoonMinutes > 0) {
        final rawAt = resetsAt.subtract(
          Duration(minutes: config.resetSoonMinutes),
        );
        final fireAt = rawAt.isBefore(now) ? now : rawAt;
        candidates.add(_buildAlert(
          sub: sub,
          window: window,
          type: AlertType.resetSoon,
          severity: AlertSeverity.info,
          scheduledAtUtc: fireAt,
          title: '${sub.displayName} resets soon',
          body: 'Window ${window.windowKey} resets in ${config.resetSoonMinutes} minutes.',
          quietHours: activeQuiet,
        ));
      }

      if (config.enableResetRecovery) {
        candidates.add(_buildAlert(
          sub: sub,
          window: window,
          type: AlertType.resetDone,
          severity: AlertSeverity.info,
          scheduledAtUtc: resetsAt,
          title: '${sub.displayName} quota reset',
          body: 'Window ${window.windowKey} quota has refreshed.',
          quietHours: activeQuiet,
        ));
      }

      // Review Focus #3: rolloverMonths > 0 suppresses all anti_waste alerts.
      if (window.rolloverMonths == 0 && config.enableAntiWaste && used != null) {
        final remaining = 100.0 - used;
        if (remaining >= config.antiWasteMinRemainingPercent) {
          final rawAt = resetsAt.subtract(
            Duration(minutes: config.antiWasteMinutes),
          );
          final fireAt = rawAt.isBefore(now) ? now : rawAt;
          candidates.add(_buildAlert(
            sub: sub,
            window: window,
            type: AlertType.antiWaste,
            severity: AlertSeverity.info,
            scheduledAtUtc: fireAt,
            title: '${sub.displayName} unused quota expiring',
            body: '${remaining.toStringAsFixed(0)}% remaining in ${window.windowKey} before reset.',
            quietHours: activeQuiet,
          ));
        }
      }
    }

    if (used != null) {
      if (used >= config.thresholdCriticalPercent) {
        candidates.add(_buildAlert(
          sub: sub,
          window: window,
          type: AlertType.thresholdHigh,
          severity: AlertSeverity.critical,
          scheduledAtUtc: now,
          title: '${sub.displayName} quota critical',
          body: 'Window ${window.windowKey} reached ${used.toStringAsFixed(0)}%.',
          quietHours: activeQuiet,
        ));
      } else if (used >= config.thresholdWarningPercent) {
        candidates.add(_buildAlert(
          sub: sub,
          window: window,
          type: AlertType.thresholdHigh,
          severity: AlertSeverity.warning,
          scheduledAtUtc: now,
          title: '${sub.displayName} quota high',
          body: 'Window ${window.windowKey} reached ${used.toStringAsFixed(0)}%.',
          quietHours: activeQuiet,
        ));
      }
    }

    if (forecast.status == PaceStatus.critical ||
        forecast.status == PaceStatus.fast) {
      final isCritical = forecast.status == PaceStatus.critical;
      candidates.add(_buildAlert(
        sub: sub,
        window: window,
        type: AlertType.paceFast,
        severity: isCritical ? AlertSeverity.critical : AlertSeverity.warning,
        scheduledAtUtc: now,
        title: isCritical
            ? '${sub.displayName} burn rate critical'
            : '${sub.displayName} burning fast',
        body: forecast.projectedEndUsagePercent != null
            ? 'Projected to hit ${forecast.projectedEndUsagePercent!.toStringAsFixed(0)}% before reset.'
            : 'Current burn pace will exhaust ${window.windowKey} early.',
        quietHours: activeQuiet,
      ));
    }

    candidates.sort((a, b) {
      final cmp = a.scheduledAtUtc.compareTo(b.scheduledAtUtc);
      return cmp != 0 ? cmp : a.type.index.compareTo(b.type.index);
    });
    return List<ScheduledAlert>.unmodifiable(candidates);
  }

  static ScheduledAlert _buildAlert({
    required Subscription sub,
    required QuotaWindowState window,
    required AlertType type,
    required AlertSeverity severity,
    required DateTime scheduledAtUtc,
    required String title,
    required String body,
    required QuietHours? quietHours,
  }) {
    var effectiveAt = scheduledAtUtc.toUtc();
    var deferred = false;
    if (quietHours != null && severity != AlertSeverity.critical) {
      final adjusted = _deferIfInQuietHours(effectiveAt, quietHours);
      if (adjusted != null) {
        effectiveAt = adjusted;
        deferred = true;
      }
    }
    return ScheduledAlert(
      id: '${sub.id}:${window.windowKey}:${type.wireValue}:${effectiveAt.toIso8601String()}',
      subscriptionId: sub.id,
      windowKey: window.windowKey,
      type: type,
      severity: severity,
      scheduledAtUtc: effectiveAt,
      title: title,
      body: body,
      deferredByQuietHours: deferred,
    );
  }

  /// Returns the UTC timestamp at the end of [quietHours] if [atUtc] falls
  /// inside the quiet window (supports both same-day and midnight-crossing
  /// windows like 23:00-07:00), or null if outside quiet hours.
  static DateTime? _deferIfInQuietHours(DateTime atUtc, QuietHours quietHours) {
    final start = quietHours.startHour % 24;
    final end = quietHours.endHour % 24;
    if (start == end) return null;

    final offset = Duration(
      minutes: ResetCalculator.parseUtcOffsetMinutes(quietHours.timezone),
    );
    final local = atUtc.add(offset);
    final hour = local.hour;

    if (start < end) {
      if (hour >= start && hour < end) {
        final wakeLocal = DateTime.utc(local.year, local.month, local.day, end);
        return wakeLocal.subtract(offset);
      }
      return null;
    }

    // Midnight-crossing window (e.g., 23:00 to 07:00).
    if (hour >= start) {
      final wakeLocal = DateTime.utc(
        local.year,
        local.month,
        local.day + 1,
        end,
      );
      return wakeLocal.subtract(offset);
    }
    if (hour < end) {
      final wakeLocal = DateTime.utc(local.year, local.month, local.day, end);
      return wakeLocal.subtract(offset);
    }
    return null;
  }
}
