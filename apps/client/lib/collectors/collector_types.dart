import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/models/subscription_models.dart';

enum CollectorStatus {
  ok,
  skipped,
  error,
}

class CollectorResult {
  const CollectorResult._({
    required this.status,
    required this.windows,
    this.message,
    this.errorCode,
  });

  factory CollectorResult.ok(
    List<QuotaWindowState> windows, {
    String? message,
  }) {
    return CollectorResult._(
      status: CollectorStatus.ok,
      windows: List<QuotaWindowState>.unmodifiable(windows),
      message: message,
    );
  }

  factory CollectorResult.skipped(
    String message, {
    String? errorCode,
  }) {
    return CollectorResult._(
      status: CollectorStatus.skipped,
      windows: const <QuotaWindowState>[],
      message: message,
      errorCode: errorCode,
    );
  }

  factory CollectorResult.error(
    String message, {
    String? errorCode,
  }) {
    return CollectorResult._(
      status: CollectorStatus.error,
      windows: const <QuotaWindowState>[],
      message: message,
      errorCode: errorCode,
    );
  }

  final CollectorStatus status;
  final List<QuotaWindowState> windows;
  final String? message;
  final String? errorCode;

  bool get isOk => status == CollectorStatus.ok;
  bool get isSkipped => status == CollectorStatus.skipped;
  bool get isError => status == CollectorStatus.error;
}

class ProcessRunResult {
  const ProcessRunResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

abstract class ProcessRunner {
  Future<ProcessRunResult> run(
    String executable,
    List<String> arguments, {
    Duration? timeout,
    String? stdinPayload,
  });
}

class DartIoProcessRunner implements ProcessRunner {
  const DartIoProcessRunner();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> arguments, {
    Duration? timeout,
    String? stdinPayload,
  }) async {
    final process = await Process.start(executable, arguments);
    if (stdinPayload != null) {
      process.stdin.write(stdinPayload);
    }
    await process.stdin.close();

    final stdoutFuture = process.stdout.transform(utf8.decoder).join();
    final stderrFuture = process.stderr.transform(utf8.decoder).join();

    final effectiveTimeout = timeout ?? const Duration(seconds: 10);
    final exitCode = await process.exitCode.timeout(
      effectiveTimeout,
      onTimeout: () {
        process.kill();
        throw TimeoutException(
          'Process "$executable" timed out after ${effectiveTimeout.inSeconds}s',
          effectiveTimeout,
        );
      },
    );

    final out = await stdoutFuture;
    final err = await stderrFuture;
    return ProcessRunResult(exitCode: exitCode, stdout: out, stderr: err);
  }
}
