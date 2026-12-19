import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/models/subscription_models.dart';
import 'collector_types.dart';

class CodexRpcAdapter {
  const CodexRpcAdapter();

  static const String _rpcRequest =
      '{"jsonrpc":"2.0","id":1,"method":"account/rateLimits/read","params":{}}\n';

  static DateTime? _parseReset(Object? raw) {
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
    final rawPercent = rawWindow['used_percent'] ??
        rawWindow['usedPercent'] ??
        rawWindow['used_percentage'];
    final rawReset = rawWindow['reset_at'] ??
        rawWindow['resets_at'] ??
        rawWindow['resetsAt'];

    double? usedPercent;
    if (rawPercent is num) {
      final d = rawPercent.toDouble();
      if (!d.isFinite) return null;
      usedPercent = d.clamp(0.0, 100.0);
    } else if (rawPercent != null) {
      return null;
    }

    final resetsAt = _parseReset(rawReset);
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

  static CollectorResult parseRateLimits(
    Map<String, dynamic> payload, {
    required String subscriptionId,
    DateTime? capturedAtUtc,
  }) {
    try {
      final capturedAt = (capturedAtUtc ?? DateTime.now().toUtc()).toUtc();
      Map<String, dynamic> root = payload;
      final resultObj = root['result'];
      if (resultObj is Map<String, dynamic>) {
        root = resultObj;
      }
      final nestedLimits = root['rate_limits'] ?? root['rateLimits'];
      if (nestedLimits is Map<String, dynamic>) {
        root = nestedLimits;
      }

      final windows = <QuotaWindowState>[];
      final primary = _parseWindow(
        rawWindow: root['primary_window'] ??
            root['primaryWindow'] ??
            root['primary'],
        subscriptionId: subscriptionId,
        windowKey: 'five_hour',
        windowType: WindowType.rollingFromFirstUse,
        capturedAt: capturedAt,
      );
      if (primary != null) windows.add(primary);

      final secondary = _parseWindow(
        rawWindow: root['secondary_window'] ??
            root['secondaryWindow'] ??
            root['secondary'],
        subscriptionId: subscriptionId,
        windowKey: 'weekly',
        windowType: WindowType.fixedWeeklyAnchor,
        capturedAt: capturedAt,
      );
      if (secondary != null) windows.add(secondary);

      if (windows.isEmpty) {
        return CollectorResult.error(
          'Codex rateLimits payload contained no valid windows',
          errorCode: 'malformed_payload',
        );
      }
      return CollectorResult.ok(windows);
    } catch (e) {
      return CollectorResult.error(
        'Failed to parse Codex rateLimits payload: $e',
        errorCode: 'malformed_payload',
      );
    }
  }

  Future<CollectorResult> probe(
    ProcessRunner runner, {
    required String subscriptionId,
    String executable = 'codex',
    DateTime? nowUtc,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    ProcessRunResult runResult;
    try {
      runResult = await runner.run(
        executable,
        const <String>['-s', 'read-only', '-a', 'never', 'app-server'],
        timeout: timeout,
        stdinPayload: _rpcRequest,
      );
    } on ProcessException catch (e) {
      return CollectorResult.skipped(
        'Codex CLI binary "$executable" not available: ${e.message}',
        errorCode: 'binary_not_found',
      );
    } on TimeoutException catch (e) {
      return CollectorResult.error(
        'Codex CLI timed out: ${e.message ?? ''}',
        errorCode: 'timeout',
      );
    } catch (e) {
      return CollectorResult.error(
        'Unexpected error launching Codex CLI: $e',
        errorCode: 'process_error',
      );
    }

    if (runResult.exitCode == 127 || runResult.exitCode == 9009) {
      return CollectorResult.skipped(
        'Codex CLI binary "$executable" not found (exit ${runResult.exitCode})',
        errorCode: 'binary_not_found',
      );
    }
    if (runResult.exitCode != 0) {
      return CollectorResult.error(
        'Codex CLI exited with code ${runResult.exitCode}: ${runResult.stderr.trim()}',
        errorCode: 'process_failed',
      );
    }

    final decoded = _extractJsonMap(runResult.stdout);
    if (decoded == null) {
      return CollectorResult.error(
        'Codex CLI returned malformed non-JSON stdout',
        errorCode: 'invalid_json',
      );
    }
    return parseRateLimits(
      decoded,
      subscriptionId: subscriptionId,
      capturedAtUtc: nowUtc,
    );
  }

  static Map<String, dynamic>? _extractJsonMap(String stdout) {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) return null;
    try {
      final whole = jsonDecode(trimmed);
      if (whole is Map<String, dynamic>) return whole;
    } catch (_) {
      // Fall back to newline-delimited JSON-RPC framing.
    }
    for (final line in trimmed.split('\n')) {
      final s = line.trim();
      if (s.isEmpty) continue;
      try {
        final obj = jsonDecode(s);
        if (obj is Map<String, dynamic> &&
            (obj.containsKey('result') ||
                obj.containsKey('rate_limits') ||
                obj.containsKey('primary_window'))) {
          return obj;
        }
      } catch (_) {
        // Ignore non-JSON log lines.
      }
    }
    return null;
  }
}
