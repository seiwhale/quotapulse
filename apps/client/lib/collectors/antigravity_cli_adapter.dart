import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/models/subscription_models.dart';
import 'collector_types.dart';

class AntigravityCliAdapter {
  const AntigravityCliAdapter();

  static DateTime? _parseReset(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      final v = raw.toDouble();
      if (!v.isFinite || v <= 0) return null;
      final ms = v > 1e12 ? v.round() : (v * 1000).round();
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim())?.toUtc();
    }
    return null;
  }

  static QuotaWindowState? _parseWindow({
    required Object? raw,
    required String subscriptionId,
    required String windowKey,
    required WindowType windowType,
    required DateTime capturedAt,
  }) {
    if (raw is! Map<String, dynamic>) return null;
    final rawUsed = raw['usedPercent'] ??
        raw['used_percent'] ??
        raw['used_percentage'];
    final rawRemaining = raw['remainingPercent'] ?? raw['remaining_percent'];

    double? usedPercent;
    if (rawUsed is num && rawUsed.isFinite) {
      usedPercent = rawUsed.toDouble().clamp(0.0, 100.0);
    } else if (rawRemaining is num && rawRemaining.isFinite) {
      usedPercent = (100.0 - rawRemaining.toDouble()).clamp(0.0, 100.0);
    } else if (rawUsed != null || rawRemaining != null) {
      return null;
    }

    final resetsAt = _parseReset(raw['resetsAt'] ?? raw['resets_at']);
    if (usedPercent == null && resetsAt == null) return null;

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

  static CollectorResult parseUsageJson(
    Map<String, dynamic> payload, {
    required String subscriptionId,
    DateTime? capturedAtUtc,
  }) {
    try {
      final capturedAt = (capturedAtUtc ?? DateTime.now().toUtc()).toUtc();
      final windows = <QuotaWindowState>[];

      final rawGroups = payload['modelGroups'] ?? payload['model_groups'];
      if (rawGroups is List<dynamic>) {
        for (final entry in rawGroups) {
          if (entry is! Map<String, dynamic>) continue;
          final groupId = (entry['id'] ?? entry['group'] ?? '').toString().trim();
          final prefix = groupId.isEmpty ? '' : '$groupId:';
          final fh = _parseWindow(
            raw: entry['five_hour'] ?? entry['fiveHour'],
            subscriptionId: subscriptionId,
            windowKey: '${prefix}five_hour',
            windowType: WindowType.rollingFromFirstUse,
            capturedAt: capturedAt,
          );
          if (fh != null) windows.add(fh);

          final wk = _parseWindow(
            raw: entry['weekly'] ?? entry['seven_day'],
            subscriptionId: subscriptionId,
            windowKey: '${prefix}weekly',
            windowType: WindowType.fixedWeeklyAnchor,
            capturedAt: capturedAt,
          );
          if (wk != null) windows.add(wk);
        }
      }

      final topRoot =
          payload['windows'] is Map<String, dynamic>
              ? payload['windows'] as Map<String, dynamic>
              : payload;
      final topFh = _parseWindow(
        raw: topRoot['five_hour'] ?? topRoot['fiveHour'],
        subscriptionId: subscriptionId,
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        capturedAt: capturedAt,
      );
      if (topFh != null) windows.add(topFh);

      final topWk = _parseWindow(
        raw: topRoot['weekly'] ?? topRoot['seven_day'],
        subscriptionId: subscriptionId,
        windowKey: 'weekly',
        windowType: WindowType.fixedWeeklyAnchor,
        capturedAt: capturedAt,
      );
      if (topWk != null) windows.add(topWk);

      if (windows.isEmpty) {
        return CollectorResult.error(
          'Antigravity usage JSON contained no valid quota windows',
          errorCode: 'malformed_payload',
        );
      }
      return CollectorResult.ok(windows);
    } catch (e) {
      return CollectorResult.error(
        'Failed to parse Antigravity usage JSON: $e',
        errorCode: 'malformed_payload',
      );
    }
  }

  Future<CollectorResult> probe(
    ProcessRunner runner, {
    required String subscriptionId,
    String executable = 'agy',
    DateTime? nowUtc,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    ProcessRunResult runResult;
    try {
      runResult = await runner.run(
        executable,
        const <String>['usage', '--json'],
        timeout: timeout,
      );
    } on ProcessException catch (e) {
      return CollectorResult.skipped(
        'Antigravity CLI binary "$executable" not available: ${e.message}',
        errorCode: 'binary_not_found',
      );
    } on TimeoutException catch (e) {
      return CollectorResult.error(
        'Antigravity CLI timed out: ${e.message ?? ''}',
        errorCode: 'timeout',
      );
    } catch (e) {
      return CollectorResult.error(
        'Unexpected error launching Antigravity CLI: $e',
        errorCode: 'process_error',
      );
    }

    if (runResult.exitCode == 127 || runResult.exitCode == 9009) {
      return CollectorResult.skipped(
        'Antigravity CLI binary "$executable" not found (exit ${runResult.exitCode})',
        errorCode: 'binary_not_found',
      );
    }
    if (runResult.exitCode != 0) {
      return CollectorResult.error(
        'Antigravity CLI exited with code ${runResult.exitCode}: ${runResult.stderr.trim()}',
        errorCode: 'process_failed',
      );
    }

    try {
      final decoded = jsonDecode(runResult.stdout.trim());
      if (decoded is! Map<String, dynamic>) {
        return CollectorResult.error(
          'Antigravity CLI stdout is not a JSON object',
          errorCode: 'invalid_json',
        );
      }
      return parseUsageJson(
        decoded,
        subscriptionId: subscriptionId,
        capturedAtUtc: nowUtc,
      );
    } catch (_) {
      return CollectorResult.error(
        'Antigravity CLI returned malformed non-JSON stdout',
        errorCode: 'invalid_json',
      );
    }
  }
}
