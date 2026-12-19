import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/models/subscription_models.dart';
import '../data/sync_client.dart';
import 'claude_statusline_adapter.dart';

typedef SnapshotsCallback = FutureOr<void> Function(
  List<QuotaWindowState> windows,
);

class LoopbackReceiverServer {
  LoopbackReceiverServer({
    required this.bearerToken,
    required this.onSnapshots,
    int port = defaultPort,
    this.maxBodyBytes = 65536,
    this.nowUtc,
    this.resolveSubscriptionId,
  }) : _requestedPort = port;

  static const int defaultPort = 47821;

  final String bearerToken;
  final SnapshotsCallback onSnapshots;
  final int _requestedPort;
  final int maxBodyBytes;
  final DateTime Function()? nowUtc;
  final String Function(String providerId)? resolveSubscriptionId;

  HttpServer? _server;

  bool get isRunning => _server != null;
  int get port => _server?.port ?? _requestedPort;
  InternetAddress get address => _server?.address ?? InternetAddress.loopbackIPv4;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      _requestedPort,
    );
    _server = server;
    unawaited(_serveLoop(server));
  }

  Future<void> stop({bool force = false}) async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: force);
    }
  }

  Future<void> _serveLoop(HttpServer server) async {
    await for (final req in server) {
      unawaited(_handleRequest(req));
    }
  }

  static bool _isAllowedExtensionOrigin(String? origin) {
    if (origin == null || origin.isEmpty) return false;
    return origin.startsWith('chrome-extension://');
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    var diff = bytesA.length ^ bytesB.length;
    final maxLen =
        bytesA.length > bytesB.length ? bytesA.length : bytesB.length;
    for (var i = 0; i < maxLen; i++) {
      final ba = i < bytesA.length ? bytesA[i] : 0;
      final bb = i < bytesB.length ? bytesB[i] : 0;
      diff |= ba ^ bb;
    }
    return diff == 0;
  }

  bool _isAuthorized(HttpRequest req) {
    final auth = req.headers.value(HttpHeaders.authorizationHeader);
    if (auth == null) return false;
    const prefix = 'bearer ';
    if (auth.length <= prefix.length) return false;
    if (auth.substring(0, prefix.length).toLowerCase() != prefix) return false;
    final candidate = auth.substring(prefix.length).trim();
    if (candidate.isEmpty) return false;
    return _constantTimeEquals(candidate, bearerToken);
  }

  void _applyCorsHeaders(HttpRequest req, String? origin) {
    if (_isAllowedExtensionOrigin(origin)) {
      req.response.headers.set('Access-Control-Allow-Origin', origin!);
      req.response.headers.set('Vary', 'Origin');
      req.response.headers.set(
        'Access-Control-Allow-Methods',
        'POST, OPTIONS',
      );
      req.response.headers.set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, X-QuotaPulse-Subscription-Id',
      );
    }
  }

  Future<void> _sendJson(
    HttpRequest req,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<String?> _readBodyLimited(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in req) {
      total += chunk.length;
      if (total > maxBodyBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes());
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final origin = req.headers.value('origin');
      _applyCorsHeaders(req, origin);

      if (req.method == 'OPTIONS') {
        if (!_isAllowedExtensionOrigin(origin)) {
          await _sendJson(req, HttpStatus.forbidden, <String, dynamic>{
            'error': 'Origin not allowed',
          });
          return;
        }
        req.response.statusCode = HttpStatus.noContent;
        await req.response.close();
        return;
      }

      if (origin != null && !_isAllowedExtensionOrigin(origin)) {
        await _sendJson(req, HttpStatus.forbidden, <String, dynamic>{
          'error': 'Origin not allowed',
        });
        return;
      }

      if (!_isAuthorized(req)) {
        await _sendJson(req, HttpStatus.unauthorized, <String, dynamic>{
          'error': 'Missing or invalid Bearer token',
        });
        return;
      }

      if (req.method != 'POST') {
        await _sendJson(req, HttpStatus.methodNotAllowed, <String, dynamic>{
          'error': 'Method not allowed',
        });
        return;
      }

      final path = req.uri.path;
      if (path != '/ingest/statusline' && path != '/ingest/extension') {
        await _sendJson(req, HttpStatus.notFound, <String, dynamic>{
          'error': 'Not found',
        });
        return;
      }

      final rawBody = await _readBodyLimited(req);
      if (rawBody == null) {
        await _sendJson(
          req,
          HttpStatus.requestEntityTooLarge,
          <String, dynamic>{'error': 'Payload exceeds limit'},
        );
        return;
      }

      Map<String, dynamic> decoded;
      try {
        final raw = jsonDecode(rawBody);
        if (raw is! Map<String, dynamic>) {
          await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
            'error': 'JSON body must be an object',
          });
          return;
        }
        decoded = raw;
      } catch (_) {
        await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
          'error': 'Invalid JSON body',
        });
        return;
      }

      final now = (nowUtc?.call() ?? DateTime.now().toUtc()).toUtc();
      if (path == '/ingest/statusline') {
        await _handleStatusLine(req, decoded, now);
      } else {
        await _handleExtension(req, decoded, now);
      }
    } catch (e) {
      try {
        await _sendJson(
          req,
          HttpStatus.internalServerError,
          <String, dynamic>{'error': 'Internal server error'},
        );
      } catch (_) {
        // Ignore if response stream already closed.
      }
    }
  }

  static String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _handleStatusLine(
    HttpRequest req,
    Map<String, dynamic> decoded,
    DateTime now,
  ) async {
    final rawSubId = decoded['subscriptionId'];
    if (rawSubId != null && rawSubId is! String) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': 'subscriptionId must be a string',
        'code': 'malformed_payload',
      });
      return;
    }

    final rawLimits = decoded['rate_limits'] ?? decoded['rateLimits'];
    try {
      assertNoForbiddenKeys(rawLimits);
    } on ForbiddenKeyException catch (e) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': e.toString(),
        'code': 'FORBIDDEN_KEY',
        'key': e.key,
        'path': e.keyPath,
      });
      return;
    }

    final headerSubId =
        _nonEmptyString(req.headers.value('x-quotapulse-subscription-id'));
    final bodySubId = _nonEmptyString(rawSubId);
    final subscriptionId = headerSubId ?? bodySubId ?? 'claude_default';

    final result = ClaudeStatusLineAdapter.parse(
      decoded,
      subscriptionId: subscriptionId,
      capturedAtUtc: now,
    );
    if (!result.isOk) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': result.message ?? 'Invalid statusLine payload',
        'code': result.errorCode ?? 'malformed_payload',
      });
      return;
    }

    final serialized = result.windows.map((w) => w.toJson()).toList();
    assertNoForbiddenKeys(serialized);

    await onSnapshots(result.windows);
    await _sendJson(req, HttpStatus.ok, <String, dynamic>{
      'accepted': result.windows.length,
      'windows': serialized,
    });
  }

  Future<void> _handleExtension(
    HttpRequest req,
    Map<String, dynamic> decoded,
    DateTime now,
  ) async {
    try {
      assertNoForbiddenKeys(decoded);
    } on ForbiddenKeyException catch (e) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': e.toString(),
        'code': 'FORBIDDEN_KEY',
        'key': e.key,
        'path': e.keyPath,
      });
      return;
    }

    final rawTopSubId = decoded['subscriptionId'];
    final rawTopProviderId = decoded['providerId'];
    final rawTopCapturedAt = decoded['capturedAt'];
    if ((rawTopSubId != null && rawTopSubId is! String) ||
        (rawTopProviderId != null && rawTopProviderId is! String) ||
        (rawTopCapturedAt != null && rawTopCapturedAt is! String)) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': 'Invalid string field in extension payload',
        'code': 'malformed_payload',
      });
      return;
    }

    final defaultSubId = _nonEmptyString(rawTopSubId);
    final defaultProviderId = _nonEmptyString(rawTopProviderId);
    final defaultCapturedAt = rawTopCapturedAt is String
        ? DateTime.tryParse(rawTopCapturedAt.trim())?.toUtc()
        : null;

    final rawWindowsField = decoded['windows'];
    if (rawWindowsField != null && rawWindowsField is! List<dynamic>) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': 'windows field must be a list',
        'code': 'malformed_payload',
      });
      return;
    }
    final rawList = rawWindowsField is List<dynamic>
        ? rawWindowsField
        : <dynamic>[decoded];

    final parsed = <QuotaWindowState>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;

      final rawItemSubId = item['subscriptionId'];
      final rawItemProviderId = item['providerId'];
      final rawWindowKey = item['windowKey'];
      final rawType = item['windowType'];
      if ((rawItemSubId != null && rawItemSubId is! String) ||
          (rawItemProviderId != null && rawItemProviderId is! String) ||
          (rawWindowKey != null && rawWindowKey is! String) ||
          (rawType != null && rawType is! String)) {
        await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
          'error': 'Invalid string field in extension window item',
          'code': 'malformed_payload',
        });
        return;
      }

      final providerId =
          _nonEmptyString(rawItemProviderId) ?? defaultProviderId;
      final resolvedFromProvider = providerId == null
          ? null
          : (resolveSubscriptionId?.call(providerId) ?? providerId);
      final subId =
          _nonEmptyString(rawItemSubId) ?? defaultSubId ?? resolvedFromProvider;
      final windowKey = _nonEmptyString(rawWindowKey);
      if (subId == null ||
          subId.isEmpty ||
          windowKey == null ||
          windowKey.isEmpty) {
        continue;
      }

      WindowType windowType = WindowType.rollingFromFirstUse;
      if (rawType is String) {
        try {
          windowType = WindowType.fromWire(rawType);
        } catch (_) {
          windowType = WindowType.rollingFromFirstUse;
        }
      }

      final rawUsedPercent = item['usedPercent'];
      final rawUsedCredits = item['usedCredits'];
      final rawTotalCredits = item['totalCredits'];
      final rawResetsAt = item['resetsAt'];
      final rawCapturedAt = item['capturedAt'];

      final resetsAt = rawResetsAt is String
          ? DateTime.tryParse(rawResetsAt.trim())?.toUtc()
          : null;
      final itemCapturedAt = rawCapturedAt is String
          ? DateTime.tryParse(rawCapturedAt.trim())?.toUtc()
          : null;
      final capturedAt = itemCapturedAt ?? defaultCapturedAt ?? now;
      final usedPercent = rawUsedPercent is num
          ? rawUsedPercent.toDouble().clamp(0.0, 100.0)
          : null;
      final usedCredits =
          rawUsedCredits is num ? rawUsedCredits.toDouble() : null;
      final totalCredits =
          rawTotalCredits is num ? rawTotalCredits.toDouble() : null;

      if (usedPercent == null && usedCredits == null && resetsAt == null) {
        continue;
      }

      parsed.add(
        QuotaWindowState(
          subscriptionId: subId,
          windowKey: windowKey,
          windowType: windowType,
          usedPercent: usedPercent,
          usedCredits: usedCredits,
          totalCredits: totalCredits,
          resetsAt: resetsAt,
          provenance: Provenance.browserExt,
          capturedAt: capturedAt,
        ),
      );
    }

    if (parsed.isEmpty) {
      await _sendJson(req, HttpStatus.badRequest, <String, dynamic>{
        'error': 'Extension payload contained no valid quota windows',
        'code': 'malformed_payload',
      });
      return;
    }

    await onSnapshots(parsed);
    await _sendJson(req, HttpStatus.ok, <String, dynamic>{
      'accepted': parsed.length,
      'windows': parsed.map((w) => w.toJson()).toList(),
    });
  }
}
