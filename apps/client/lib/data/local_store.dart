import 'dart:convert';
import 'dart:io';

import '../core/models/subscription_models.dart';
import 'provenance_merger.dart';

abstract class QuotaStore {
  static const Duration defaultHistoryRetention = Duration(days: 90);

  Future<List<Subscription>> listSubscriptions({bool includeDeleted = false});

  Future<Subscription?> getSubscription(String id);

  Future<void> upsertSubscription(Subscription subscription);

  Future<void> deleteSubscription(String id, {DateTime? deletedAtUtc});

  Future<List<QuotaWindowState>> listWindows({String? subscriptionId});

  Future<QuotaWindowState?> getWindow(String subscriptionId, String windowKey);

  Future<QuotaWindowState> upsertWindow(
    QuotaWindowState incoming, {
    DateTime? nowUtc,
  });

  Future<void> appendHistory(UsageSnapshotPoint point);

  Future<List<UsageSnapshotPoint>> listHistory({
    String? subscriptionId,
    String? windowKey,
    DateTime? sinceUtc,
  });

  Future<int> pruneHistoryOlderThan(
    Duration retention, {
    DateTime? nowUtc,
  });

  Future<String?> getSyncCursor();

  Future<void> setSyncCursor(String? cursor);

  Future<String> exportJson();

  Future<String> exportCsv();

  Future<void> clear();
}

class InMemoryQuotaStore implements QuotaStore {
  final Map<String, Subscription> _subscriptions = <String, Subscription>{};
  final Map<String, QuotaWindowState> _windows = <String, QuotaWindowState>{};
  final List<UsageSnapshotPoint> _history = <UsageSnapshotPoint>[];
  String? _syncCursor;

  static String _windowKey(String subscriptionId, String windowKey) =>
      '$subscriptionId::$windowKey';

  @override
  Future<List<Subscription>> listSubscriptions({
    bool includeDeleted = false,
  }) async {
    final items = _subscriptions.values
        .where((s) => includeDeleted || !s.deleted)
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return items;
  }

  @override
  Future<Subscription?> getSubscription(String id) async => _subscriptions[id];

  @override
  Future<void> upsertSubscription(Subscription subscription) async {
    final merged = ProvenanceMerger.mergeSubscription(
      _subscriptions[subscription.id],
      subscription,
    );
    _subscriptions[subscription.id] = merged;
  }

  @override
  Future<void> deleteSubscription(String id, {DateTime? deletedAtUtc}) async {
    final existing = _subscriptions[id];
    if (existing == null) return;
    _subscriptions[id] = existing.copyWith(
      deleted: true,
      updatedAt: (deletedAtUtc ?? DateTime.now().toUtc()).toUtc(),
    );
  }

  @override
  Future<List<QuotaWindowState>> listWindows({String? subscriptionId}) async {
    final items = _windows.values
        .where((w) => subscriptionId == null || w.subscriptionId == subscriptionId)
        .toList()
      ..sort((a, b) {
        final c = a.subscriptionId.compareTo(b.subscriptionId);
        return c != 0 ? c : a.windowKey.compareTo(b.windowKey);
      });
    return items;
  }

  @override
  Future<QuotaWindowState?> getWindow(
    String subscriptionId,
    String windowKey,
  ) async {
    return _windows[_windowKey(subscriptionId, windowKey)];
  }

  @override
  Future<QuotaWindowState> upsertWindow(
    QuotaWindowState incoming, {
    DateTime? nowUtc,
  }) async {
    final key = _windowKey(incoming.subscriptionId, incoming.windowKey);
    final merged = ProvenanceMerger.mergeWindow(
      _windows[key],
      incoming,
      (nowUtc ?? DateTime.now().toUtc()).toUtc(),
    );
    _windows[key] = merged;
    return merged;
  }

  @override
  Future<void> appendHistory(UsageSnapshotPoint point) async {
    final capturedMs = point.capturedAt.toUtc().millisecondsSinceEpoch;
    final duplicate = _history.any(
      (p) =>
          (point.id != null && p.id == point.id) ||
          (p.subscriptionId == point.subscriptionId &&
              p.windowKey == point.windowKey &&
              p.capturedAt.toUtc().millisecondsSinceEpoch == capturedMs),
    );
    if (!duplicate) {
      _history.add(point);
      _history.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
    }
  }

  @override
  Future<List<UsageSnapshotPoint>> listHistory({
    String? subscriptionId,
    String? windowKey,
    DateTime? sinceUtc,
  }) async {
    return _history.where((p) {
      if (subscriptionId != null && p.subscriptionId != subscriptionId) {
        return false;
      }
      if (windowKey != null && p.windowKey != windowKey) return false;
      if (sinceUtc != null && p.capturedAt.toUtc().isBefore(sinceUtc.toUtc())) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  @override
  Future<int> pruneHistoryOlderThan(
    Duration retention, {
    DateTime? nowUtc,
  }) async {
    final cutoff = (nowUtc ?? DateTime.now().toUtc()).toUtc().subtract(retention);
    final before = _history.length;
    _history.removeWhere((p) => p.capturedAt.toUtc().isBefore(cutoff));
    return before - _history.length;
  }

  @override
  Future<String?> getSyncCursor() async => _syncCursor;

  @override
  Future<void> setSyncCursor(String? cursor) async {
    _syncCursor = cursor;
  }

  Map<String, dynamic> toSnapshotMap() {
    final subs = _subscriptions.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final wins = _windows.values.toList()
      ..sort((a, b) {
        final c = a.subscriptionId.compareTo(b.subscriptionId);
        return c != 0 ? c : a.windowKey.compareTo(b.windowKey);
      });
    return <String, dynamic>{
      'schemaVersion': '1.0',
      'syncCursor': _syncCursor,
      'subscriptions': subs.map((s) => s.toJson()).toList(),
      'windows': wins.map((w) => w.toJson()).toList(),
      'history': _history.map((h) => h.toJson()).toList(),
    };
  }

  void loadSnapshotMap(Map<String, dynamic> map) {
    _subscriptions.clear();
    _windows.clear();
    _history.clear();
    _syncCursor = map['syncCursor'] as String?;

    final rawSubs = map['subscriptions'] as List<dynamic>? ?? const <dynamic>[];
    for (final item in rawSubs) {
      final sub = Subscription.fromJson(item as Map<String, dynamic>);
      _subscriptions[sub.id] = sub;
    }

    final rawWins = map['windows'] as List<dynamic>? ?? const <dynamic>[];
    for (final item in rawWins) {
      final win = QuotaWindowState.fromJson(item as Map<String, dynamic>);
      _windows[_windowKey(win.subscriptionId, win.windowKey)] = win;
    }

    final rawHist = map['history'] as List<dynamic>? ?? const <dynamic>[];
    for (final item in rawHist) {
      _history.add(UsageSnapshotPoint.fromJson(item as Map<String, dynamic>));
    }
    _history.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
  }

  @override
  Future<String> exportJson() async {
    final payload = toSnapshotMap()
      ..['exportedAt'] = DateTime.now().toUtc().toIso8601String();
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  @override
  Future<String> exportCsv() async {
    final buf = StringBuffer()
      ..writeln(
        'subscription_id,provider_id,tier_id,window_key,used_percent,used_credits,provenance,captured_at',
      );
    for (final h in _history) {
      final sub = _subscriptions[h.subscriptionId];
      final cols = <String>[
        h.subscriptionId,
        sub?.providerId ?? '',
        sub?.tierId ?? '',
        h.windowKey,
        h.usedPercent?.toString() ?? '',
        h.usedCredits?.toString() ?? '',
        h.provenance.wireValue,
        h.capturedAt.toUtc().toIso8601String(),
      ];
      buf.writeln(cols.map(_escapeCsv).join(','));
    }
    return buf.toString();
  }

  @override
  Future<void> clear() async {
    _subscriptions.clear();
    _windows.clear();
    _history.clear();
    _syncCursor = null;
  }

  static String _escapeCsv(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}

class JsonFileQuotaStore implements QuotaStore {
  JsonFileQuotaStore(this.filePath);

  final String filePath;
  final InMemoryQuotaStore _memory = InMemoryQuotaStore();
  Future<void>? _loadFuture;
  int _writeCounter = 0;
  Future<void> _writeChain = Future<void>.value();

  Future<void> _loadFromDisk() async {
    final file = File(filePath);
    if (!await file.exists()) return;
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    _memory.loadSnapshotMap(decoded);
  }

  Future<void> _ensureLoaded() {
    final existing = _loadFuture;
    if (existing != null) return existing;
    final future = _loadFromDisk().catchError((Object err, StackTrace st) {
      _loadFuture = null;
      Error.throwWithStackTrace(err, st);
    });
    _loadFuture = future;
    return future;
  }

  Future<void> _persist() {
    final encoded =
        const JsonEncoder.withIndent('  ').convert(_memory.toSnapshotMap());
    final writeFuture = _writeChain.then((_) async {
      final target = File(filePath);
      await target.parent.create(recursive: true);
      _writeCounter += 1;
      final tmpFile = File('$filePath.tmp.$pid.$_writeCounter');
      try {
        await tmpFile.writeAsString(encoded, flush: true);
        await tmpFile.rename(filePath);
      } catch (_) {
        try {
          if (await tmpFile.exists()) {
            await tmpFile.delete();
          }
        } catch (_) {
          // Best-effort cleanup of temp file.
        }
        rethrow;
      }
    });
    _writeChain = writeFuture.catchError((Object _) {});
    return writeFuture;
  }

  @override
  Future<List<Subscription>> listSubscriptions({
    bool includeDeleted = false,
  }) async {
    await _ensureLoaded();
    return _memory.listSubscriptions(includeDeleted: includeDeleted);
  }

  @override
  Future<Subscription?> getSubscription(String id) async {
    await _ensureLoaded();
    return _memory.getSubscription(id);
  }

  @override
  Future<void> upsertSubscription(Subscription subscription) async {
    await _ensureLoaded();
    await _memory.upsertSubscription(subscription);
    await _persist();
  }

  @override
  Future<void> deleteSubscription(String id, {DateTime? deletedAtUtc}) async {
    await _ensureLoaded();
    await _memory.deleteSubscription(id, deletedAtUtc: deletedAtUtc);
    await _persist();
  }

  @override
  Future<List<QuotaWindowState>> listWindows({String? subscriptionId}) async {
    await _ensureLoaded();
    return _memory.listWindows(subscriptionId: subscriptionId);
  }

  @override
  Future<QuotaWindowState?> getWindow(
    String subscriptionId,
    String windowKey,
  ) async {
    await _ensureLoaded();
    return _memory.getWindow(subscriptionId, windowKey);
  }

  @override
  Future<QuotaWindowState> upsertWindow(
    QuotaWindowState incoming, {
    DateTime? nowUtc,
  }) async {
    await _ensureLoaded();
    final winner = await _memory.upsertWindow(incoming, nowUtc: nowUtc);
    await _persist();
    return winner;
  }

  @override
  Future<void> appendHistory(UsageSnapshotPoint point) async {
    await _ensureLoaded();
    await _memory.appendHistory(point);
    await _persist();
  }

  @override
  Future<List<UsageSnapshotPoint>> listHistory({
    String? subscriptionId,
    String? windowKey,
    DateTime? sinceUtc,
  }) async {
    await _ensureLoaded();
    return _memory.listHistory(
      subscriptionId: subscriptionId,
      windowKey: windowKey,
      sinceUtc: sinceUtc,
    );
  }

  @override
  Future<int> pruneHistoryOlderThan(
    Duration retention, {
    DateTime? nowUtc,
  }) async {
    await _ensureLoaded();
    final removed =
        await _memory.pruneHistoryOlderThan(retention, nowUtc: nowUtc);
    if (removed > 0) {
      await _persist();
    }
    return removed;
  }

  @override
  Future<String?> getSyncCursor() async {
    await _ensureLoaded();
    return _memory.getSyncCursor();
  }

  @override
  Future<void> setSyncCursor(String? cursor) async {
    await _ensureLoaded();
    await _memory.setSyncCursor(cursor);
    await _persist();
  }

  @override
  Future<String> exportJson() async {
    await _ensureLoaded();
    return _memory.exportJson();
  }

  @override
  Future<String> exportCsv() async {
    await _ensureLoaded();
    return _memory.exportCsv();
  }

  @override
  Future<void> clear() async {
    await _ensureLoaded();
    await _memory.clear();
    await _persist();
  }
}

/// Resolves a stable per-user application data directory for persistent local
/// storage (`store.json` and `loopback_token`).
String resolveDefaultDataDir({Map<String, String>? env}) {
  final environment = env ?? Platform.environment;
  final sep = Platform.pathSeparator;
  if (Platform.isWindows) {
    final appData = environment['APPDATA'];
    if (appData != null && appData.trim().isNotEmpty) {
      return '$appData${sep}quotapulse';
    }
    final profile = environment['USERPROFILE'];
    if (profile != null && profile.trim().isNotEmpty) {
      return '$profile$sep.quotapulse';
    }
  }
  final xdg = environment['XDG_DATA_HOME'];
  if (!Platform.isMacOS && xdg != null && xdg.trim().isNotEmpty) {
    return '$xdg${sep}quotapulse';
  }
  final home = environment['HOME'];
  if (home != null && home.trim().isNotEmpty) {
    return '$home$sep.quotapulse';
  }
  return '${Directory.systemTemp.path}${sep}quotapulse';
}

/// Loads a persisted loopback Bearer token from [tokenFilePath], or writes
/// [fallbackToken] atomically with best-effort `0600` POSIX permissions.
Future<String> loadOrCreatePersistedToken(
  String tokenFilePath,
  String fallbackToken,
) async {
  final file = File(tokenFilePath);
  if (await file.exists()) {
    final existing = (await file.readAsString()).trim();
    if (existing.isNotEmpty) {
      return existing;
    }
  }
  await file.parent.create(recursive: true);
  final tmpFile = File('$tokenFilePath.tmp.$pid');
  try {
    await tmpFile.writeAsString('$fallbackToken\n', flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', <String>['600', tmpFile.path]);
      } catch (_) {
        // Best-effort POSIX permission hardening.
      }
    }
    await tmpFile.rename(tokenFilePath);
  } catch (_) {
    try {
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    } catch (_) {}
    rethrow;
  }
  return fallbackToken;
}
