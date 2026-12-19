import '../models/subscription_models.dart';

enum RoiLabel {
  idle,
  underutilized,
  optimal,
  capped,
}

class RoiReport {
  const RoiReport({
    required this.score0to100,
    required this.label,
    required this.hitCapCount,
    required this.suggestedAction,
    required this.estimatedMonthlySavingsUsd,
    this.peakUsagePercent = 0.0,
    this.averageUsagePercent = 0.0,
  });

  final int score0to100;
  final RoiLabel label;
  final int hitCapCount;
  final String suggestedAction;
  final double estimatedMonthlySavingsUsd;
  final double peakUsagePercent;
  final double averageUsagePercent;
}

class RoiAnalyzer {
  const RoiAnalyzer._();

  static const double capThresholdPercent = 95.0;
  static const double capResetBelowPercent = 80.0;
  static const Duration capEpisodeMinGap = Duration(hours: 5);
  static const int cappedEpisodeThreshold = 6;
  static const double idlePeakThresholdPercent = 25.0;

  static RoiReport analyze(
    Subscription sub,
    List<UsageSnapshotPoint> history30d,
    DateTime nowUtc,
  ) {
    final now = nowUtc.toUtc();
    final cutoff = now.subtract(const Duration(days: 30));
    final monthlyPrice = (sub.monthlyPrice ?? 0.0) < 0 ? 0.0 : (sub.monthlyPrice ?? 0.0);

    final recent = history30d.where((pt) {
      if (pt.subscriptionId != sub.id || pt.usedPercent == null) return false;
      final at = pt.capturedAt.toUtc();
      return !at.isBefore(cutoff) && !at.isAfter(now);
    }).toList();

    if (recent.isEmpty) {
      return RoiReport(
        score0to100: 0,
        label: RoiLabel.idle,
        hitCapCount: 0,
        peakUsagePercent: 0.0,
        averageUsagePercent: 0.0,
        suggestedAction:
            'No usage recorded in the past 30 days. Consider downgrading or cancelling this subscription.',
        estimatedMonthlySavingsUsd: _roundCurrency(monthlyPrice),
      );
    }

    var peak = 0.0;
    var sum = 0.0;
    for (final pt in recent) {
      final val = pt.usedPercent!.clamp(0.0, 100.0);
      if (val > peak) peak = val;
      sum += val;
    }
    final avg = sum / recent.length;
    final hitCapCount = _countCapEpisodes(recent);

    if (hitCapCount >= cappedEpisodeThreshold) {
      final score = (85 - (hitCapCount - cappedEpisodeThreshold) * 3).clamp(50, 85);
      return RoiReport(
        score0to100: score,
        label: RoiLabel.capped,
        hitCapCount: hitCapCount,
        peakUsagePercent: peak,
        averageUsagePercent: avg,
        suggestedAction:
            'Hit quota cap $hitCapCount times in 30 days. Consider upgrading to a higher tier to avoid throttling.',
        estimatedMonthlySavingsUsd: 0.0,
      );
    }

    if (peak < idlePeakThresholdPercent) {
      final savings = peak == 0.0 ? monthlyPrice : monthlyPrice * 0.5;
      return RoiReport(
        score0to100: peak.round().clamp(0, 24),
        label: RoiLabel.idle,
        hitCapCount: hitCapCount,
        peakUsagePercent: peak,
        averageUsagePercent: avg,
        suggestedAction:
            'Peak usage was only ${peak.toStringAsFixed(0)}% in 30 days. Consider downgrading or cancelling to save money.',
        estimatedMonthlySavingsUsd: _roundCurrency(savings),
      );
    }

    if (avg < 40.0 && peak < 60.0) {
      final score = (avg * 0.6 + peak * 0.4).round().clamp(25, 59);
      return RoiReport(
        score0to100: score,
        label: RoiLabel.underutilized,
        hitCapCount: hitCapCount,
        peakUsagePercent: peak,
        averageUsagePercent: avg,
        suggestedAction:
            'Underutilized plan (peak ${peak.toStringAsFixed(0)}%). Check if a lower tier meets your needs.',
        estimatedMonthlySavingsUsd: _roundCurrency(monthlyPrice * 0.25),
      );
    }

    final score = (avg * 0.5 + peak * 0.5).round().clamp(60, 100);
    return RoiReport(
      score0to100: score,
      label: RoiLabel.optimal,
      hitCapCount: hitCapCount,
      peakUsagePercent: peak,
      averageUsagePercent: avg,
      suggestedAction:
          'Healthy quota utilization. Current tier matches your workload well.',
      estimatedMonthlySavingsUsd: 0.0,
    );
  }

  static int _countCapEpisodes(List<UsageSnapshotPoint> points) {
    final byWindow = <String, List<UsageSnapshotPoint>>{};
    for (final pt in points) {
      byWindow.putIfAbsent(pt.windowKey, () => <UsageSnapshotPoint>[]).add(pt);
    }

    var totalEpisodes = 0;
    for (final group in byWindow.values) {
      group.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
      var inCap = false;
      DateTime? lastCapAt;

      for (final pt in group) {
        final pct = pt.usedPercent!.clamp(0.0, 100.0);
        final at = pt.capturedAt.toUtc();
        if (pct >= capThresholdPercent) {
          final isNewCycle = !inCap ||
              (lastCapAt != null && at.difference(lastCapAt) >= capEpisodeMinGap);
          if (isNewCycle) {
            totalEpisodes++;
            inCap = true;
          }
          lastCapAt = at;
        } else if (pct < capResetBelowPercent) {
          inCap = false;
        }
      }
    }
    return totalEpisodes;
  }

  static double _roundCurrency(double amount) {
    return (amount * 100).roundToDouble() / 100;
  }
}
