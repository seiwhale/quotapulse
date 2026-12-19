import 'dart:convert';
import 'dart:io';

import '../core/models/subscription_models.dart';

/// Matches `FORBIDDEN_KEY_PATTERN` in `apps/server/src/security/sanitize.ts`.
final RegExp forbiddenKeyPattern = RegExp(
  r'token|cookie|apikey|api_key|sessionkey|session_key|password|prompt|secret|authorization',
  caseSensitive: false,
);

class ForbiddenKeyException implements Exception {
  const ForbiddenKeyException({
    required this.key,
    required this.keyPath,
  });

  final String key;
  final String keyPath;

  @override
  String toString() =>
      'ForbiddenKeyException: Forbidden sensitive key "$key" detected at "$keyPath"';
}

void assertNoForbiddenKeys(Object? payload) {
  _inspectNode(payload, '', Set<Object>.identity());
}

void _inspectNode(Object? value, String currentPath, Set<Object> seen) {
  if (value == null || value is num || value is String || value is bool) {
    return;
  }
  if (!seen.add(value)) {
    return;
  }
  if (value is List<dynamic>) {
    for (var i = 0; i < value.length; i++) {
      _inspectNode(value[i], '$currentPath[$i]', seen);
    }
    return;
  }
  if (value is Map<dynamic, dynamic>) {
    for (final entry in value.entries) {
      final key = entry.key.toString();
      final nextPath = currentPath.isEmpty ? key : '$currentPath.$key';
      if (forbiddenKeyPattern.hasMatch(key)) {
        throw ForbiddenKeyException(key: key, keyPath: nextPath);
      }
      _inspectNode(entry.value, nextPath, seen);
    }
  }
}

Object? stripForbiddenKeys(Object? payload) {
  if (payload is List<dynamic>) {
    return payload.map(stripForbiddenKeys).toList();
  }
  if (payload is Map<dynamic, dynamic>) {
    final clean = <String, dynamic>{};
    for (final entry in payload.entries) {
      final key = entry.key.toString();
      if (forbiddenKeyPattern.hasMatch(key)) continue;
      clean[key] = stripForbiddenKeys(entry.value);
    }
    return clean;
  }
  return payload;
}

class HttpTransportRequest {
  const HttpTransportRequest({
    required this.method,
    required this.uri,
    required this.headers,
    this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;
}

class HttpTransportResponse {
  const HttpTransportResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  final int statusCode;
  final Map<String, String> headers;
  final String body;
}

abstract class HttpTransport {
  Future<HttpTransportResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
  });

  void close();
}

class CallbackHttpTransport implements HttpTransport {
  CallbackHttpTransport(this._handler);

  final Future<HttpTransportResponse> Function(HttpTransportRequest request)
      _handler;

  @override
  Future<HttpTransportResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
  }) {
    final normalized = <String, String>{
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    };
    return _handler(
      HttpTransportRequest(
        method: method,
        uri: uri,
        headers: normalized,
        body: body,
      ),
    );
  }

  @override
  void close() {}
}

class DartIoHttpTransport implements HttpTransport {
  DartIoHttpTransport({Duration timeout = const Duration(seconds: 15)})
      : _timeout = timeout,
        _client = HttpClient()..connectionTimeout = timeout;

  final Duration _timeout;
  final HttpClient _client;

  @override
  Future<HttpTransportResponse> send({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
  }) async {
    final req = await _client.openUrl(method, uri).timeout(_timeout);
    headers.forEach(req.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body);
      req.headers.set(HttpHeaders.contentLengthHeader, bytes.length);
      req.add(bytes);
    }
    final res = await req.close().timeout(_timeout);
    final resBody = await res.transform(utf8.decoder).join().timeout(_timeout);
    final resHeaders = <String, String>{};
    res.headers.forEach((name, values) {
      resHeaders[name.toLowerCase()] = values.join(', ');
    });
    return HttpTransportResponse(
      statusCode: res.statusCode,
      headers: resHeaders,
      body: resBody,
    );
  }

  @override
  void close() {
    _client.close(force: true);
  }
}

class SyncApiException implements Exception {
  const SyncApiException({
    required this.statusCode,
    required this.message,
  });

  final int statusCode;
  final String message;

  @override
  String toString() => 'SyncApiException($statusCode): $message';
}

class AuthSession {
  const AuthSession({
    required this.userId,
    required this.deviceId,
    required this.accessToken,
    this.recoveryKey,
  });

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      userId: json['userId'] as String,
      deviceId: json['deviceId'] as String,
      accessToken: json['accessToken'] as String,
      recoveryKey: json['recoveryKey'] as String?,
    );
  }

  final String userId;
  final String deviceId;
  final String accessToken;
  final String? recoveryKey;
}

class PairingCodeResult {
  const PairingCodeResult({
    required this.code,
    required this.expiresAt,
  });

  factory PairingCodeResult.fromJson(Map<String, dynamic> json) {
    return PairingCodeResult(
      code: json['code'] as String,
      expiresAt: DateTime.parse(json['expiresAt'] as String).toUtc(),
    );
  }

  final String code;
  final DateTime expiresAt;
}

class SyncRejection {
  const SyncRejection({
    required this.type,
    required this.key,
    required this.reason,
  });

  factory SyncRejection.fromJson(Map<String, dynamic> json) {
    return SyncRejection(
      type: json['type'] as String,
      key: json['key'] as String,
      reason: json['reason'] as String,
    );
  }

  final String type;
  final String key;
  final String reason;
}

class SyncPushResult {
  const SyncPushResult({
    required this.accepted,
    required this.rejected,
    required this.rejections,
    required this.serverTime,
  });

  factory SyncPushResult.fromJson(Map<String, dynamic> json) {
    final rawRej = json['rejections'] as List<dynamic>? ?? const <dynamic>[];
    return SyncPushResult(
      accepted: (json['accepted'] as num).toInt(),
      rejected: (json['rejected'] as num).toInt(),
      rejections: rawRej
          .map((e) => SyncRejection.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      serverTime: DateTime.parse(json['serverTime'] as String).toUtc(),
    );
  }

  final int accepted;
  final int rejected;
  final List<SyncRejection> rejections;
  final DateTime serverTime;
}

class SyncPullResult {
  const SyncPullResult({
    required this.subscriptions,
    required this.windows,
    required this.serverTime,
  });

  factory SyncPullResult.fromJson(Map<String, dynamic> json) {
    final rawSubs =
        json['subscriptions'] as List<dynamic>? ?? const <dynamic>[];
    final rawWins = json['windows'] as List<dynamic>? ?? const <dynamic>[];
    return SyncPullResult(
      subscriptions: rawSubs
          .map((e) => Subscription.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      windows: rawWins
          .map((e) => QuotaWindowState.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      serverTime: DateTime.parse(json['serverTime'] as String).toUtc(),
    );
  }

  final List<Subscription> subscriptions;
  final List<QuotaWindowState> windows;
  final DateTime serverTime;
}

class SyncRoundTripResult {
  const SyncRoundTripResult({
    required this.push,
    required this.pull,
  });

  final SyncPushResult push;
  final SyncPullResult pull;
}

class TeamPoolSnapshot {
  const TeamPoolSnapshot({
    this.id,
    required this.providerId,
    this.poolLabel,
    this.usedUsd,
    this.budgetUsd,
    this.usedPercent,
    this.usedCredits,
    this.totalCredits,
    this.resetsAt,
    this.provenance = Provenance.officialApi,
    required this.capturedAt,
  });

  final String? id;
  final String providerId;
  final String? poolLabel;
  final double? usedUsd;
  final double? budgetUsd;
  final double? usedPercent;
  final double? usedCredits;
  final double? totalCredits;
  final DateTime? resetsAt;
  final Provenance provenance;
  final DateTime capturedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id != null) 'id': id,
        'providerId': providerId,
        if (poolLabel != null) 'poolLabel': poolLabel,
        if (usedUsd != null) 'usedUsd': usedUsd,
        if (budgetUsd != null) 'budgetUsd': budgetUsd,
        if (usedPercent != null) 'usedPercent': usedPercent,
        if (usedCredits != null) 'usedCredits': usedCredits,
        if (totalCredits != null) 'totalCredits': totalCredits,
        if (resetsAt != null) 'resetsAt': resetsAt!.toUtc().toIso8601String(),
        'provenance': provenance.wireValue,
        'capturedAt': capturedAt.toUtc().toIso8601String(),
      };
}

class TeamSummaryResponse {
  const TeamSummaryResponse({
    required this.workspaceId,
    required this.workspaceName,
    required this.viewerRole,
    required this.totalSpendUsd,
    required this.monthlyBudgetUsd,
    this.budgetUsedPercent,
    required this.raw,
  });

  factory TeamSummaryResponse.fromJson(Map<String, dynamic> json) {
    final ws = json['workspace'] as Map<String, dynamic>;
    final agg = json['aggregate'] as Map<String, dynamic>;
    return TeamSummaryResponse(
      workspaceId: ws['id'] as String,
      workspaceName: ws['name'] as String,
      viewerRole: json['viewerRole'] as String,
      totalSpendUsd: (agg['totalSpendUsd'] as num).toDouble(),
      monthlyBudgetUsd: (agg['monthlyBudgetUsd'] as num).toDouble(),
      budgetUsedPercent: (agg['budgetUsedPercent'] as num?)?.toDouble(),
      raw: json,
    );
  }

  final String workspaceId;
  final String workspaceName;
  final String viewerRole;
  final double totalSpendUsd;
  final double monthlyBudgetUsd;
  final double? budgetUsedPercent;
  final Map<String, dynamic> raw;
}

class CreateTeamResult {
  const CreateTeamResult({
    required this.workspaceId,
    required this.name,
    required this.monthlyBudgetUsd,
    required this.currency,
    required this.inviteCode,
    required this.readonlyToken,
    required this.role,
  });

  factory CreateTeamResult.fromJson(Map<String, dynamic> json) {
    return CreateTeamResult(
      workspaceId: json['workspaceId'] as String,
      name: json['name'] as String,
      monthlyBudgetUsd: (json['monthlyBudgetUsd'] as num?)?.toDouble() ?? 0.0,
      currency: (json['currency'] as String?) ?? 'USD',
      inviteCode: json['inviteCode'] as String,
      readonlyToken: json['readonlyToken'] as String,
      role: (json['role'] as String?) ?? 'admin',
    );
  }

  final String workspaceId;
  final String name;
  final double monthlyBudgetUsd;
  final String currency;
  final String inviteCode;
  final String readonlyToken;
  final String role;
}

class JoinTeamResult {
  const JoinTeamResult({
    required this.workspaceId,
    required this.name,
    required this.role,
    required this.displayName,
  });

  factory JoinTeamResult.fromJson(Map<String, dynamic> json) {
    return JoinTeamResult(
      workspaceId: json['workspaceId'] as String,
      name: json['name'] as String,
      role: (json['role'] as String?) ?? 'member',
      displayName: (json['displayName'] as String?) ?? 'Member',
    );
  }

  final String workspaceId;
  final String name;
  final String role;
  final String displayName;
}

class RotateTeamTokenResult {
  const RotateTeamTokenResult({
    required this.workspaceId,
    required this.readonlyToken,
    required this.rotatedAt,
  });

  factory RotateTeamTokenResult.fromJson(Map<String, dynamic> json) {
    return RotateTeamTokenResult(
      workspaceId: json['workspaceId'] as String,
      readonlyToken: json['readonlyToken'] as String,
      rotatedAt: DateTime.parse(json['rotatedAt'] as String).toUtc(),
    );
  }

  final String workspaceId;
  final String readonlyToken;
  final DateTime rotatedAt;
}

class AlertChannelConfig {
  const AlertChannelConfig({
    this.id,
    required this.type,
    this.name,
    required this.url,
    this.topic,
    this.headers,
    this.enabled = true,
  });

  final String? id;
  final String type;
  final String? name;
  final String url;
  final String? topic;
  final Map<String, String>? headers;
  final bool enabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id != null) 'id': id,
        'type': type,
        if (name != null) 'name': name,
        'url': url,
        if (topic != null) 'topic': topic,
        if (headers != null) 'headers': headers,
        'enabled': enabled,
      };
}

class SyncClient {
  SyncClient({
    required this.baseUrl,
    HttpTransport? transport,
    String? accessToken,
  })  : _transport = transport ?? DartIoHttpTransport(),
        _accessToken = accessToken;

  final Uri baseUrl;
  final HttpTransport _transport;
  String? _accessToken;

  String? get accessToken => _accessToken;

  set accessToken(String? value) {
    _accessToken = value;
  }

  void close() => _transport.close();

  Uri _resolve(String path, [Map<String, String>? query]) {
    final normalizedBase = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(
      path: '$normalizedBase$path',
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  Map<String, String> _headers({bool requireAuth = false}) {
    final headers = <String, String>{
      'accept': 'application/json',
      'content-type': 'application/json',
    };
    if (requireAuth) {
      final token = _accessToken;
      if (token == null || token.isEmpty) {
        throw const SyncApiException(
          statusCode: 401,
          message: 'Missing access token for authenticated SyncClient call',
        );
      }
      headers['authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Map<String, dynamic> _decodeResponse(HttpTransportResponse res) {
    Map<String, dynamic>? decoded;
    if (res.body.trim().isNotEmpty) {
      final raw = jsonDecode(res.body);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = decoded?['error']?.toString() ?? res.body;
      throw SyncApiException(statusCode: res.statusCode, message: msg);
    }
    return decoded ?? <String, dynamic>{};
  }

  Future<AuthSession> register({
    required String deviceName,
    required String platform,
    String? inviteCode,
  }) async {
    final payload = <String, dynamic>{
      'deviceName': deviceName,
      'platform': platform,
      if (inviteCode != null) 'inviteCode': inviteCode,
    };
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/auth/register'),
      headers: _headers(),
      body: jsonEncode(payload),
    );
    final session = AuthSession.fromJson(_decodeResponse(res));
    _accessToken = session.accessToken;
    return session;
  }

  Future<PairingCodeResult> createPairingCode() async {
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/auth/pairing-code'),
      headers: _headers(requireAuth: true),
      body: '{}',
    );
    return PairingCodeResult.fromJson(_decodeResponse(res));
  }

  Future<AuthSession> pairWithCode({
    required String code,
    required String deviceName,
    required String platform,
  }) async {
    final payload = <String, dynamic>{
      'code': code,
      'deviceName': deviceName,
      'platform': platform,
    };
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/auth/pair'),
      headers: _headers(),
      body: jsonEncode(payload),
    );
    final session = AuthSession.fromJson(_decodeResponse(res));
    _accessToken = session.accessToken;
    return session;
  }

  Future<SyncRoundTripResult> pushAndPull({
    required List<Subscription> subscriptions,
    required List<QuotaWindowState> windows,
    List<UsageSnapshotPoint> history = const <UsageSnapshotPoint>[],
    String? since,
    Map<String, dynamic>? extraPayload,
  }) async {
    final payload = <String, dynamic>{
      'subscriptions': subscriptions.map((s) => s.toJson()).toList(),
      'windows': windows.map((w) => w.toJson()).toList(),
      'history': history.map((h) => h.toJson()).toList(),
      if (extraPayload != null) ...extraPayload,
    };
    assertNoForbiddenKeys(payload);

    final pushRes = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/sync/push'),
      headers: _headers(requireAuth: true),
      body: jsonEncode(payload),
    );
    final pushResult = SyncPushResult.fromJson(_decodeResponse(pushRes));

    final pullRes = await _transport.send(
      method: 'GET',
      uri: _resolve(
        '/v1/sync/pull',
        since == null ? null : <String, String>{'since': since},
      ),
      headers: _headers(requireAuth: true),
    );
    final pullResult = SyncPullResult.fromJson(_decodeResponse(pullRes));
    return SyncRoundTripResult(push: pushResult, pull: pullResult);
  }

  Future<int> pushTeamPoolSnapshot({
    required String workspaceId,
    required List<TeamPoolSnapshot> snapshots,
    Map<String, dynamic>? extraPayload,
  }) async {
    final payload = <String, dynamic>{
      'snapshots': snapshots.map((s) => s.toJson()).toList(),
      if (extraPayload != null) ...extraPayload,
    };
    assertNoForbiddenKeys(payload);

    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/teams/$workspaceId/pool-snapshots'),
      headers: _headers(requireAuth: true),
      body: jsonEncode(payload),
    );
    final body = _decodeResponse(res);
    return (body['accepted'] as num?)?.toInt() ?? snapshots.length;
  }

  Future<TeamSummaryResponse> fetchTeamSummary({
    required String workspaceId,
  }) async {
    final res = await _transport.send(
      method: 'GET',
      uri: _resolve('/v1/teams/$workspaceId/summary'),
      headers: _headers(requireAuth: true),
    );
    return TeamSummaryResponse.fromJson(_decodeResponse(res));
  }

  Future<CreateTeamResult> createTeam({
    required String name,
    String displayName = 'Admin',
    double monthlyBudgetUsd = 0.0,
    String currency = 'USD',
  }) async {
    final payload = <String, dynamic>{
      'name': name,
      'displayName': displayName,
      'monthlyBudgetUsd': monthlyBudgetUsd,
      'currency': currency,
    };
    assertNoForbiddenKeys(payload);
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/teams'),
      headers: _headers(requireAuth: true),
      body: jsonEncode(payload),
    );
    return CreateTeamResult.fromJson(_decodeResponse(res));
  }

  Future<JoinTeamResult> joinTeam({
    required String inviteCode,
    required String displayName,
  }) async {
    final payload = <String, dynamic>{
      'inviteCode': inviteCode,
      'displayName': displayName,
    };
    assertNoForbiddenKeys(payload);
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/teams/join'),
      headers: _headers(requireAuth: true),
      body: jsonEncode(payload),
    );
    return JoinTeamResult.fromJson(_decodeResponse(res));
  }

  Future<RotateTeamTokenResult> rotateTeamToken({
    required String workspaceId,
  }) async {
    final res = await _transport.send(
      method: 'POST',
      uri: _resolve('/v1/teams/$workspaceId/rotate-token'),
      headers: _headers(requireAuth: true),
      body: '{}',
    );
    return RotateTeamTokenResult.fromJson(_decodeResponse(res));
  }

  Future<List<Map<String, dynamic>>> putAlertChannels(
    List<AlertChannelConfig> channels,
  ) async {
    final payload = <String, dynamic>{
      'channels': channels.map((c) => c.toJson()).toList(),
    };
    final res = await _transport.send(
      method: 'PUT',
      uri: _resolve('/v1/alerts/channels'),
      headers: _headers(requireAuth: true),
      body: jsonEncode(payload),
    );
    final body = _decodeResponse(res);
    final rawList = body['channels'] as List<dynamic>? ?? const <dynamic>[];
    return rawList.cast<Map<String, dynamic>>();
  }
}
