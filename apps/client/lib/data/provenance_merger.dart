import '../core/models/subscription_models.dart';

class MergeDecision {
  const MergeDecision({
    required this.accepted,
    required this.winner,
    required this.reason,
  });

  final bool accepted;
  final QuotaWindowState winner;
  final String reason;
}

class ProvenanceMerger {
  const ProvenanceMerger._();

  /// Matches `STALE_OVERRIDE_MS` (7,200,000 ms = 2 hours) on the sync server.
  static const Duration staleOverrideThreshold = Duration(hours: 2);

  static int priorityOf(Provenance provenance) => provenance.priority;

  static bool isSnapshotStale(QuotaWindowState state, DateTime nowUtc) {
    final diff = nowUtc.toUtc().difference(state.capturedAt.toUtc());
    return diff > staleOverrideThreshold;
  }

  static MergeDecision evaluateWindow(
    QuotaWindowState? existing,
    QuotaWindowState incoming,
    DateTime nowUtc,
  ) {
    if (existing == null) {
      return MergeDecision(
        accepted: true,
        winner: incoming,
        reason: 'no_existing_snapshot',
      );
    }

    final existingPrio = priorityOf(existing.provenance);
    final incomingPrio = priorityOf(incoming.provenance);
    final existingMs = existing.capturedAt.toUtc().millisecondsSinceEpoch;
    final incomingMs = incoming.capturedAt.toUtc().millisecondsSinceEpoch;
    final thresholdMs = staleOverrideThreshold.inMilliseconds;

    if (incomingPrio < existingPrio) {
      if (incomingMs - existingMs > thresholdMs) {
        return MergeDecision(
          accepted: true,
          winner: incoming,
          reason: 'higher_provenance_stale_override',
        );
      }
      return MergeDecision(
        accepted: false,
        winner: existing,
        reason: 'lower_provenance_cannot_overwrite_fresh_snapshot',
      );
    }

    if (incomingPrio == existingPrio) {
      if (incomingMs >= existingMs) {
        return MergeDecision(
          accepted: true,
          winner: incoming,
          reason: 'newer_or_equal_same_provenance',
        );
      }
      return MergeDecision(
        accepted: false,
        winner: existing,
        reason: 'older_snapshot',
      );
    }

    if (existingMs - incomingMs <= thresholdMs) {
      return MergeDecision(
        accepted: true,
        winner: incoming,
        reason: 'higher_provenance_accepted',
      );
    }
    return MergeDecision(
      accepted: false,
      winner: existing,
      reason: 'higher_provenance_snapshot_too_stale',
    );
  }

  static QuotaWindowState mergeWindow(
    QuotaWindowState? existing,
    QuotaWindowState incoming,
    DateTime nowUtc,
  ) {
    return evaluateWindow(existing, incoming, nowUtc).winner;
  }

  static Subscription mergeSubscription(
    Subscription? existing,
    Subscription incoming,
  ) {
    if (existing == null) return incoming;
    final existingMs = existing.updatedAt.toUtc().millisecondsSinceEpoch;
    final incomingMs = incoming.updatedAt.toUtc().millisecondsSinceEpoch;
    return incomingMs >= existingMs ? incoming : existing;
  }
}
