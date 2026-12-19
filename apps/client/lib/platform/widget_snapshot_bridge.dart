import 'dart:convert';
import 'dart:io';

class WidgetSnapshotEntry {
  const WidgetSnapshotEntry({
    required this.subscriptionId,
    required this.displayName,
    required this.windowKey,
    this.usedPercent,
    this.resetsAtUtc,
    required this.provenance,
    required this.isStale,
  });

  final String subscriptionId;
  final String displayName;
  final String windowKey;
  final double? usedPercent;
  final DateTime? resetsAtUtc;
  final String provenance;
  final bool isStale;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'subscriptionId': subscriptionId,
        'displayName': displayName,
        'windowKey': windowKey,
        'usedPercent': usedPercent,
        'resetsAt': resetsAtUtc?.toUtc().toIso8601String(),
        'provenance': provenance,
        'isStale': isStale,
      };
}

class WidgetSnapshotPayload {
  const WidgetSnapshotPayload({
    required this.generatedAtUtc,
    required this.entries,
  });

  final DateTime generatedAtUtc;
  final List<WidgetSnapshotEntry> entries;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': '1.0',
        'generatedAt': generatedAtUtc.toUtc().toIso8601String(),
        'entries': entries.map((e) => e.toJson()).toList(),
      };
}

/// Platform abstraction for writing home-screen / desktop widget JSON snapshots
/// (iOS WidgetKit AppGroup JSON, Android Glance DataStore, macOS WidgetKit).
abstract class WidgetSnapshotBridge {
  Future<void> writeSnapshot(WidgetSnapshotPayload payload);

  WidgetSnapshotPayload? get latestSnapshot;
}

class InMemoryWidgetSnapshotBridge implements WidgetSnapshotBridge {
  WidgetSnapshotPayload? _latest;

  @override
  WidgetSnapshotPayload? get latestSnapshot => _latest;

  @override
  Future<void> writeSnapshot(WidgetSnapshotPayload payload) async {
    _latest = payload;
  }
}

class FileWidgetSnapshotBridge implements WidgetSnapshotBridge {
  FileWidgetSnapshotBridge(this.filePath);

  final String filePath;
  WidgetSnapshotPayload? _latest;
  int _writeSeq = 0;
  Future<void> _writeChain = Future<void>.value();

  @override
  WidgetSnapshotPayload? get latestSnapshot => _latest;

  @override
  Future<void> writeSnapshot(WidgetSnapshotPayload payload) {
    _latest = payload;
    final json = const JsonEncoder.withIndent('  ').convert(payload.toJson());
    final writeFuture = _writeChain.then((_) async {
      final target = File(filePath);
      await target.parent.create(recursive: true);
      final seq = ++_writeSeq;
      final tmp = File('$filePath.tmp.$pid.$seq');
      try {
        await tmp.writeAsString(json, flush: true);
        await tmp.rename(filePath);
      } catch (_) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (_) {
          // Best-effort temp file cleanup.
        }
        rethrow;
      }
    });
    _writeChain = writeFuture.catchError((Object _) {});
    return writeFuture;
  }
}
