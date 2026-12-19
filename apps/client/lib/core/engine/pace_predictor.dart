import 'dart:math' as math;

import '../models/subscription_models.dart';

enum PaceStatus {
  insufficientData,
  underused,
  onTrack,
  fast,
  critical,
}

class PaceForecast {
  const PaceForecast({
    required this.status,
    required this.timeProgressPercent,
    this.burnRatePerHour,
    this.projectedEndUsagePercent,
    this.projectedDepletionAt,
  });

  final PaceStatus status;
  final double timeProgressPercent;
  final double? burnRatePerHour;
  final double? projectedEndUsagePercent;
  final DateTime? projectedDepletionAt;
}

class _MeasuredPoint {
  const _MeasuredPoint(this.capturedAt, this.usedPercent);

  final DateTime capturedAt;
  final double usedPercent;
}

class PacePredictor {
  const PacePredictor._();

  static const Duration minHistorySpan = Duration(minutes: 15);
  static const int minPointCount = 2;

  static PaceForecast predict(
    QuotaWindowState window,
    List<UsageSnapshotPoint> history,
    DateTime nowUtc,
  ) {
    final now = nowUtc.toUtc();
    final end = window.resetsAt?.toUtc();
    final start = _resolveStart(window, end);
    final timeProgress = _computeTimeProgress(start, end, now);

    final points = _extractWindowPoints(window, history, start, now);
    if (points.length < minPointCount) {
      return PaceForecast(
        status: PaceStatus.insufficientData,
        timeProgressPercent: timeProgress,
      );
    }

    final totalSpan = points.last.capturedAt.difference(points.first.capturedAt);
    if (totalSpan < minHistorySpan) {
      return PaceForecast(
        status: PaceStatus.insufficientData,
        timeProgressPercent: timeProgress,
      );
    }

    final burnRate = _computeWeightedBurnRate(points, totalSpan);
    final currentUsed = window.effectiveUsedPercent ?? points.last.usedPercent;
    final remainingHours = (end != null && end.isAfter(now))
        ? end.difference(now).inMicroseconds / Duration.microsecondsPerHour
        : 0.0;
    final projectedEnd = math.max(
      currentUsed,
      currentUsed + burnRate * remainingHours,
    );
    final depletionAt = _computeDepletion(currentUsed, burnRate, now, end);
    final status = _classify(currentUsed, projectedEnd);

    return PaceForecast(
      status: status,
      timeProgressPercent: timeProgress,
      burnRatePerHour: burnRate,
      projectedEndUsagePercent: projectedEnd,
      projectedDepletionAt: depletionAt,
    );
  }

  static DateTime? _resolveStart(QuotaWindowState window, DateTime? end) {
    if (window.startedAt != null) return window.startedAt!.toUtc();
    if (end == null) return null;
    switch (window.windowType) {
      case WindowType.rollingFromFirstUse:
        return end.subtract(const Duration(hours: 5));
      case WindowType.dailyUtc:
        return end.subtract(const Duration(hours: 24));
      case WindowType.fixedWeeklyAnchor:
        return end.subtract(const Duration(days: 7));
      case WindowType.monthlyCalendarFirst:
      case WindowType.monthlyBillingDay:
        return end.subtract(const Duration(days: 30));
    }
  }

  static double _computeTimeProgress(
    DateTime? start,
    DateTime? end,
    DateTime now,
  ) {
    if (start == null || end == null || !end.isAfter(start)) return 0.0;
    final totalMs = end.difference(start).inMilliseconds;
    final elapsedMs = now.difference(start).inMilliseconds;
    return (elapsedMs / totalMs * 100.0).clamp(0.0, 100.0);
  }

  static List<_MeasuredPoint> _extractWindowPoints(
    QuotaWindowState window,
    List<UsageSnapshotPoint> history,
    DateTime? start,
    DateTime now,
  ) {
    final matching = <_MeasuredPoint>[];
    for (final pt in history) {
      if (pt.subscriptionId != window.subscriptionId ||
          pt.windowKey != window.windowKey) {
        continue;
      }
      final at = pt.capturedAt.toUtc();
      if (at.isAfter(now)) continue;
      if (start != null && at.isBefore(start)) continue;
      final pct = _resolvePointPercent(pt, window.totalCredits);
      if (pct == null) continue;
      matching.add(_MeasuredPoint(at, pct));
    }
    matching.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));

    // Trim any earlier cycle if a sharp reset drop (>10%) occurred.
    var cycleStartIndex = 0;
    for (var i = 1; i < matching.length; i++) {
      if (matching[i].usedPercent + 10.0 < matching[i - 1].usedPercent) {
        cycleStartIndex = i;
      }
    }
    return cycleStartIndex == 0 ? matching : matching.sublist(cycleStartIndex);
  }

  static double? _resolvePointPercent(
    UsageSnapshotPoint pt,
    double? totalCredits,
  ) {
    if (pt.usedPercent != null) return pt.usedPercent!.clamp(0.0, 100.0);
    if (pt.usedCredits != null && totalCredits != null && totalCredits > 0) {
      return (pt.usedCredits! / totalCredits * 100.0).clamp(0.0, 100.0);
    }
    return null;
  }

  static double _computeWeightedBurnRate(
    List<_MeasuredPoint> points,
    Duration totalSpan,
  ) {
    final totalSpanUs = totalSpan.inMicroseconds.toDouble();
    final lastUs = points.last.capturedAt.microsecondsSinceEpoch.toDouble();
    var weightedRateSum = 0.0;
    var weightSum = 0.0;

    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final dtUs = curr.capturedAt.difference(prev.capturedAt).inMicroseconds;
      if (dtUs <= 0) continue;

      final dtHours = dtUs / Duration.microsecondsPerHour;
      final delta = math.max(0.0, curr.usedPercent - prev.usedPercent);
      final segmentRate = delta / dtHours;

      final midUs = (prev.capturedAt.microsecondsSinceEpoch +
              curr.capturedAt.microsecondsSinceEpoch) /
          2.0;
      final normalizedAge =
          totalSpanUs > 0 ? ((lastUs - midUs) / totalSpanUs).clamp(0.0, 1.0) : 0.0;
      final recencyWeight = math.exp(-2.0 * normalizedAge);
      final weight = dtHours * recencyWeight;

      weightedRateSum += segmentRate * weight;
      weightSum += weight;
    }

    if (weightSum <= 0) return 0.0;
    return weightedRateSum / weightSum;
  }

  static DateTime? _computeDepletion(
    double currentUsed,
    double burnRatePerHour,
    DateTime now,
    DateTime? end,
  ) {
    if (currentUsed >= 100.0) return now;
    if (burnRatePerHour <= 0) return null;
    final hoursToDeplete = (100.0 - currentUsed) / burnRatePerHour;
    final depletion = now.add(
      Duration(
        microseconds: (hoursToDeplete * Duration.microsecondsPerHour).round(),
      ),
    );
    if (end != null && depletion.isAfter(end)) {
      return null;
    }
    return depletion;
  }

  static PaceStatus _classify(double currentUsed, double projectedEnd) {
    if (currentUsed >= 95.0 || projectedEnd >= 130.0) {
      return PaceStatus.critical;
    }
    if (currentUsed >= 80.0 || projectedEnd >= 105.0) {
      return PaceStatus.fast;
    }
    if (projectedEnd < 60.0) {
      return PaceStatus.underused;
    }
    return PaceStatus.onTrack;
  }
}
