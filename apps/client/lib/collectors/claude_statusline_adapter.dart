import '../core/models/subscription_models.dart';
import 'collector_types.dart';

class ClaudeStatusLineAdapter {
  const ClaudeStatusLineAdapter._();

  static DateTime? _parseResetTimestamp(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      final value = raw.toDouble();
      if (!value.isFinite || value <= 0) return null;
      final ms = value > 1e12 ? value.round() : (value * 1000).round();
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    return null;
  }

  static QuotaWindowState? _parseWindow({
    required Object? rawWindow,
    required String subscriptionId,
    required String windowKey,
    required WindowType windowType,
    required DateTime capturedAt,
  }) {
    if (rawWindow is! Map<String, dynamic>) return null;
    final rawPercent = rawWindow['used_percentage'] ?? rawWindow['usedPercent'];
    final rawResetsAt = rawWindow['resets_at'] ?? rawWindow['resetsAt'];

    double? usedPercent;
    if (rawPercent is num) {
      final d = rawPercent.toDouble();
      if (!d.isFinite) return null;
      usedPercent = d.clamp(0.0, 100.0);
    } else if (rawPercent != null) {
      return null;
    }

    final resetsAt = _parseResetTimestamp(rawResetsAt);
    if (usedPercent == null && resetsAt == null) {
      return null;
    }

    return QuotaWindowState(
      subscriptionId: subscriptionId,
      windowKey: windowKey,
      windowType: windowType,
      usedPercent: usedPercent,
      resetsAt: resetsAt,
      provenance: Provenance.officialCli,
      capturedAt: capturedAt,
    );
  }

  static CollectorResult parse(
    Map<String, dynamic> payload, {
    required String subscriptionId,
    DateTime? capturedAtUtc,
  }) {
    try {
      final capturedAt = (capturedAtUtc ?? DateTime.now().toUtc()).toUtc();
      final rawLimits = payload['rate_limits'] ?? payload['rateLimits'];
      if (rawLimits is! Map<String, dynamic>) {
        return CollectorResult.error(
          'Missing rate_limits object in Claude statusLine payload',
          errorCode: 'malformed_payload',
        );
      }

      final windows = <QuotaWindowState>[];
      final fiveHour = _parseWindow(
        rawWindow: rawLimits['five_hour'] ?? rawLimits['fiveHour'],
        subscriptionId: subscriptionId,
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        capturedAt: capturedAt,
      );
      if (fiveHour != null) {
        windows.add(fiveHour);
      }

      final sevenDay = _parseWindow(
        rawWindow: rawLimits['seven_day'] ?? rawLimits['sevenDay'],
        subscriptionId: subscriptionId,
        windowKey: 'weekly',
        windowType: WindowType.fixedWeeklyAnchor,
        capturedAt: capturedAt,
      );
      if (sevenDay != null) {
        windows.add(sevenDay);
      }

      if (windows.isEmpty) {
        return CollectorResult.error(
          'Claude statusLine rate_limits contained no valid quota windows',
          errorCode: 'malformed_payload',
        );
      }

      return CollectorResult.ok(windows);
    } catch (e) {
      return CollectorResult.error(
        'Failed to parse Claude statusLine payload: $e',
        errorCode: 'malformed_payload',
      );
    }
  }

  static String _shellSingleQuote(String input) {
    final sanitized = input.replaceAll(RegExp(r'[\r\n\x00]'), '');
    return "'${sanitized.replaceAll("'", "'\\''")}'";
  }

  /// Generates a safe POSIX shell hook snippet for Claude Code `statusLine`.
  static String generateHookScript({
    required int port,
    required String bearerToken,
    String subscriptionId = 'claude_default',
  }) {
    final authHeader = _shellSingleQuote('Authorization: Bearer $bearerToken');
    final subHeader =
        _shellSingleQuote('X-QuotaPulse-Subscription-Id: $subscriptionId');
    final url = _shellSingleQuote('http://127.0.0.1:$port/ingest/statusline');
    return '#!/usr/bin/env sh\n'
        'set -eu\n'
        'payload=\$(cat)\n'
        'printf "%s" "\$payload" | curl -sS --max-time 2 -X POST \\\n'
        '  -H \'Content-Type: application/json\' \\\n'
        '  -H $authHeader \\\n'
        '  -H $subHeader \\\n'
        '  --data-binary @- \\\n'
        '  $url >/dev/null 2>&1 || true\n';
  }
}
