import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quotapulse_client/collectors/antigravity_cli_adapter.dart';
import 'package:quotapulse_client/collectors/claude_statusline_adapter.dart';
import 'package:quotapulse_client/collectors/codex_rpc_adapter.dart';
import 'package:quotapulse_client/collectors/collector_types.dart';
import 'package:quotapulse_client/collectors/loopback_server.dart';
import 'package:quotapulse_client/collectors/official_api_adapters.dart';
import 'package:quotapulse_client/core/engine/alert_scheduler.dart';
import 'package:quotapulse_client/core/models/catalog_models.dart';
import 'package:quotapulse_client/core/models/subscription_models.dart';
import 'package:quotapulse_client/data/local_store.dart';
import 'package:quotapulse_client/data/provenance_merger.dart';
import 'package:quotapulse_client/data/sync_client.dart';
import 'package:quotapulse_client/state/app_controller.dart';

void main() {
  group('ProvenanceMerger (Review Focus #4)', () {
    final baseTime = DateTime.utc(2026, 12, 19, 10, 0, 0);

    QuotaWindowState makeWindow({
      required Provenance provenance,
      required DateTime capturedAt,
      double usedPercent = 40.0,
    }) {
      return QuotaWindowState(
        subscriptionId: 'sub_claude',
        windowKey: 'five_hour',
        usedPercent: usedPercent,
        resetsAt: baseTime.add(const Duration(hours: 5)),
        provenance: provenance,
        capturedAt: capturedAt,
      );
    }

    test('preserves fresh official_cli over newer manual_clock within 2h', () {
      final existing = makeWindow(
        provenance: Provenance.officialCli,
        capturedAt: baseTime,
        usedPercent: 42.0,
      );
      final incoming = makeWindow(
        provenance: Provenance.manualClock,
        capturedAt: baseTime.add(const Duration(hours: 2)),
        usedPercent: 80.0,
      );

      final merged = ProvenanceMerger.mergeWindow(
        existing,
        incoming,
        baseTime.add(const Duration(hours: 2)),
      );
      expect(merged.provenance, Provenance.officialCli);
      expect(merged.usedPercent, 42.0);
    });

    test('allows lower-trust override once higher-trust snapshot is > 2h stale',
        () {
      final existing = makeWindow(
        provenance: Provenance.officialCli,
        capturedAt: baseTime,
        usedPercent: 42.0,
      );
      final incoming = makeWindow(
        provenance: Provenance.manualClock,
        capturedAt: baseTime.add(const Duration(hours: 2, seconds: 1)),
        usedPercent: 85.0,
      );

      final merged = ProvenanceMerger.mergeWindow(
        existing,
        incoming,
        baseTime.add(const Duration(hours: 2, seconds: 1)),
      );
      expect(merged.provenance, Provenance.manualClock);
      expect(merged.usedPercent, 85.0);
    });

    test('enforces full priority order official_cli > official_api > browser_ext > manual_clock',
        () {
      final apiWin = makeWindow(
        provenance: Provenance.officialApi,
        capturedAt: baseTime,
        usedPercent: 30.0,
      );
      final extWin = makeWindow(
        provenance: Provenance.browserExt,
        capturedAt: baseTime.add(const Duration(minutes: 30)),
        usedPercent: 50.0,
      );
      final cliWin = makeWindow(
        provenance: Provenance.officialCli,
        capturedAt: baseTime.add(const Duration(minutes: 10)),
        usedPercent: 35.0,
      );

      final m1 = ProvenanceMerger.mergeWindow(
        apiWin,
        extWin,
        baseTime.add(const Duration(minutes: 30)),
      );
      expect(m1.provenance, Provenance.officialApi);

      final m2 = ProvenanceMerger.mergeWindow(
        extWin,
        cliWin,
        baseTime.add(const Duration(minutes: 30)),
      );
      expect(m2.provenance, Provenance.officialCli);
      expect(m2.usedPercent, 35.0);
    });
  });

  group('QuotaStore (JsonFileQuotaStore & InMemoryQuotaStore)', () {
    test('persists atomically, prunes >90d history, and exports JSON & CSV',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('qp_store_test_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final filePath = '${tmpDir.path}/store.json';
      final now = DateTime.utc(2026, 12, 19, 12, 0, 0);
      final store = JsonFileQuotaStore(filePath);

      await store.upsertSubscription(
        Subscription(
          id: 'sub_1',
          providerId: 'claude',
          tierId: 'pro',
          customLabel: 'Claude, "Work"',
          monthlyPrice: 20,
          updatedAt: now,
        ),
      );

      await store.upsertWindow(
        QuotaWindowState(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          usedPercent: 33.5,
          provenance: Provenance.officialCli,
          capturedAt: now,
        ),
        nowUtc: now,
      );

      // Lower-trust snapshot within 2h must NOT overwrite official_cli in store
      final afterLow = await store.upsertWindow(
        QuotaWindowState(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          usedPercent: 90.0,
          provenance: Provenance.manualClock,
          capturedAt: now.add(const Duration(minutes: 30)),
        ),
        nowUtc: now.add(const Duration(minutes: 30)),
      );
      expect(afterLow.provenance, Provenance.officialCli);
      expect(afterLow.usedPercent, 33.5);

      await store.appendHistory(
        UsageSnapshotPoint(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          usedPercent: 10.0,
          provenance: Provenance.officialCli,
          capturedAt: now.subtract(const Duration(days: 95)),
        ),
      );
      await store.appendHistory(
        UsageSnapshotPoint(
          subscriptionId: 'sub_1',
          windowKey: 'five_hour',
          usedPercent: 33.5,
          provenance: Provenance.officialCli,
          capturedAt: now.subtract(const Duration(days: 5)),
        ),
      );

      final removed = await store.pruneHistoryOlderThan(
        QuotaStore.defaultHistoryRetention,
        nowUtc: now,
      );
      expect(removed, 1);

      await store.setSyncCursor('2026-12-19T12:00:00.000Z');

      // Reload from disk in a fresh JsonFileQuotaStore instance
      final reloaded = JsonFileQuotaStore(filePath);
      final subs = await reloaded.listSubscriptions();
      expect(subs, hasLength(1));
      expect(subs.first.customLabel, 'Claude, "Work"');
      final history = await reloaded.listHistory();
      expect(history, hasLength(1));
      expect(history.first.usedPercent, 33.5);
      expect(await reloaded.getSyncCursor(), '2026-12-19T12:00:00.000Z');

      final jsonExport = jsonDecode(await reloaded.exportJson())
          as Map<String, dynamic>;
      expect(jsonExport['subscriptions'], hasLength(1));
      expect(jsonExport['history'], hasLength(1));

      final csvExport = await reloaded.exportCsv();
      expect(csvExport, contains('subscription_id,provider_id,tier_id'));
      expect(csvExport, contains('sub_1,claude,pro,five_hour,33.5'));
    });
  });

  group('SyncClient (Zero Credentials Off-Device & REST Contract)', () {
    test('blocks forbidden keys client-side before sending any HTTP request',
        () async {
      var requestCount = 0;
      final transport = CallbackHttpTransport((req) async {
        requestCount += 1;
        return const HttpTransportResponse(
          statusCode: 200,
          headers: <String, String>{},
          body: '{}',
        );
      });

      final client = SyncClient(
        baseUrl: Uri.parse('http://localhost:8787'),
        transport: transport,
        accessToken: 'jwt-valid-token',
      );

      await expectLater(
        () => client.pushAndPull(
          subscriptions: const <Subscription>[],
          windows: const <QuotaWindowState>[],
          extraPayload: <String, dynamic>{
            'meta': <String, dynamic>{'apiKey': 'sk-secret-123'},
          },
        ),
        throwsA(isA<ForbiddenKeyException>()),
      );

      await expectLater(
        () => client.pushTeamPoolSnapshot(
          workspaceId: 'ws_1',
          snapshots: <TeamPoolSnapshot>[
            TeamPoolSnapshot(
              providerId: 'openai_org',
              usedUsd: 40,
              budgetUsd: 200,
              capturedAt: DateTime.utc(2026, 12, 19, 12, 0),
            ),
          ],
          extraPayload: const <String, dynamic>{'session_key': 'sess_abc'},
        ),
        throwsA(isA<ForbiddenKeyException>()),
      );

      expect(requestCount, 0);
    });

    test('executes register, pair, pushAndPull, and fetchTeamSummary', () async {
      final seenPaths = <String>[];
      final transport = CallbackHttpTransport((req) async {
        seenPaths.add('${req.method} ${req.uri.path}');
        if (req.uri.path == '/v1/auth/register') {
          return HttpTransportResponse(
            statusCode: 201,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'userId': 'u_1',
              'deviceId': 'd_1',
              'accessToken': 'tok_1',
              'recoveryKey': 'qp_rk_abc',
            }),
          );
        }
        if (req.uri.path == '/v1/auth/pairing-code') {
          expect(req.headers['authorization'], 'Bearer tok_1');
          return HttpTransportResponse(
            statusCode: 201,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'code': '123456',
              'expiresAt': '2026-12-19T12:15:00.000Z',
            }),
          );
        }
        if (req.uri.path == '/v1/sync/push') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'accepted': 1,
              'rejected': 0,
              'rejections': <dynamic>[],
              'serverTime': '2026-12-19T12:00:00.000Z',
            }),
          );
        }
        if (req.uri.path == '/v1/sync/pull') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'subscriptions': <dynamic>[],
              'windows': <dynamic>[],
              'serverTime': '2026-12-19T12:00:01.000Z',
            }),
          );
        }
        if (req.uri.path == '/v1/teams/ws_1/summary') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'workspace': <String, dynamic>{
                'id': 'ws_1',
                'name': 'Eng Team',
                'monthlyBudgetUsd': 500,
                'currency': 'USD',
              },
              'viewerRole': 'admin',
              'aggregate': <String, dynamic>{
                'totalSpendUsd': 120.5,
                'monthlyBudgetUsd': 500,
                'budgetUsedPercent': 24.1,
              },
              'poolSnapshots': <dynamic>[],
              'seats': <dynamic>[],
            }),
          );
        }
        return const HttpTransportResponse(
          statusCode: 404,
          headers: <String, String>{},
          body: '{"error":"not found"}',
        );
      });

      final client = SyncClient(
        baseUrl: Uri.parse('http://localhost:8787'),
        transport: transport,
      );

      final session = await client.register(
        deviceName: 'MacBook',
        platform: 'macos',
      );
      expect(session.accessToken, 'tok_1');
      final pairing = await client.createPairingCode();
      expect(pairing.code, '123456');

      final sync = await client.pushAndPull(
        subscriptions: const <Subscription>[],
        windows: const <QuotaWindowState>[],
        since: '2026-12-19T11:00:00.000Z',
      );
      expect(sync.push.accepted, 1);
      final summary = await client.fetchTeamSummary(workspaceId: 'ws_1');
      expect(summary.workspaceName, 'Eng Team');
      expect(summary.totalSpendUsd, 120.5);
      expect(seenPaths, <String>[
        'POST /v1/auth/register',
        'POST /v1/auth/pairing-code',
        'POST /v1/sync/push',
        'GET /v1/sync/pull',
        'GET /v1/teams/ws_1/summary',
      ]);
    });

    test('supports createTeam, joinTeam, rotateTeamToken, and putAlertChannels',
        () async {
      final seenPaths = <String>[];
      final transport = CallbackHttpTransport((req) async {
        seenPaths.add('${req.method} ${req.uri.path}');
        if (req.uri.path == '/v1/teams' && req.method == 'POST') {
          return HttpTransportResponse(
            statusCode: 201,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'workspaceId': 'ws_new',
              'name': 'Core Team',
              'monthlyBudgetUsd': 400,
              'currency': 'USD',
              'inviteCode': 'qp_inv_123',
              'readonlyToken': 'qp_ro_123',
              'role': 'admin',
            }),
          );
        }
        if (req.uri.path == '/v1/teams/join' && req.method == 'POST') {
          return HttpTransportResponse(
            statusCode: 201,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'workspaceId': 'ws_new',
              'name': 'Core Team',
              'role': 'member',
              'displayName': 'Bob',
            }),
          );
        }
        if (req.uri.path == '/v1/teams/ws_new/rotate-token') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'workspaceId': 'ws_new',
              'readonlyToken': 'qp_ro_456',
              'rotatedAt': '2026-12-19T13:00:00.000Z',
            }),
          );
        }
        if (req.uri.path == '/v1/alerts/channels' && req.method == 'PUT') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'channels': <Map<String, dynamic>>[
                <String, dynamic>{'id': 'ch_1', 'type': 'ntfy', 'enabled': true},
              ],
            }),
          );
        }
        return const HttpTransportResponse(
          statusCode: 404,
          headers: <String, String>{},
          body: '{"error":"not found"}',
        );
      });

      final client = SyncClient(
        baseUrl: Uri.parse('http://localhost:8787'),
        transport: transport,
        accessToken: 'tok_valid',
      );

      final created = await client.createTeam(
        name: 'Core Team',
        monthlyBudgetUsd: 400,
      );
      expect(created.workspaceId, 'ws_new');
      expect(created.readonlyToken, 'qp_ro_123');

      final joined = await client.joinTeam(
        inviteCode: 'qp_inv_123',
        displayName: 'Bob',
      );
      expect(joined.role, 'member');

      final rotated = await client.rotateTeamToken(workspaceId: 'ws_new');
      expect(rotated.readonlyToken, 'qp_ro_456');

      final channels = await client.putAlertChannels(<AlertChannelConfig>[
        const AlertChannelConfig(
          type: 'ntfy',
          url: 'https://ntfy.sh/qp-test',
          topic: 'qp-test',
        ),
      ]);
      expect(channels, hasLength(1));
      expect(seenPaths, <String>[
        'POST /v1/teams',
        'POST /v1/teams/join',
        'POST /v1/teams/ws_new/rotate-token',
        'PUT /v1/alerts/channels',
      ]);
    });
  });

  group('LoopbackReceiverServer', () {
    Future<HttpTransportResponse> sendRaw({
      required int port,
      required String method,
      required String path,
      Map<String, String> headers = const <String, String>{},
      String? body,
    }) async {
      final transport = DartIoHttpTransport();
      try {
        return await transport.send(
          method: method,
          uri: Uri.parse('http://127.0.0.1:$port$path'),
          headers: headers,
          body: body,
        );
      } finally {
        transport.close();
      }
    }

    test('rejects missing/wrong Bearer token with 401 and restricts CORS',
        () async {
      final received = <QuotaWindowState>[];
      final server = LoopbackReceiverServer(
        bearerToken: 'secret-loopback-token',
        port: 0,
        onSnapshots: received.addAll,
      );
      await server.start();
      addTearDown(server.stop);

      expect(server.address, InternetAddress.loopbackIPv4);
      expect(server.port, greaterThan(0));

      final missingAuth = await sendRaw(
        port: server.port,
        method: 'POST',
        path: '/ingest/statusline',
        body: '{}',
      );
      expect(missingAuth.statusCode, 401);

      final wrongAuth = await sendRaw(
        port: server.port,
        method: 'POST',
        path: '/ingest/statusline',
        headers: const <String, String>{'authorization': 'Bearer wrong-token'},
        body: '{}',
      );
      expect(wrongAuth.statusCode, 401);

      // Non-extension CORS preflight rejected
      final evilPreflight = await sendRaw(
        port: server.port,
        method: 'OPTIONS',
        path: '/ingest/extension',
        headers: const <String, String>{'origin': 'https://evil.example'},
      );
      expect(evilPreflight.statusCode, 403);
      expect(evilPreflight.headers['access-control-allow-origin'], isNull);

      // Extension CORS preflight allowed
      final extPreflight = await sendRaw(
        port: server.port,
        method: 'OPTIONS',
        path: '/ingest/extension',
        headers: const <String, String>{
          'origin': 'chrome-extension://abcdefghijklmnop',
        },
      );
      expect(extPreflight.statusCode, 204);
      expect(
        extPreflight.headers['access-control-allow-origin'],
        'chrome-extension://abcdefghijklmnop',
      );
      expect(received, isEmpty);
    });

    test('ingests valid Claude statusLine & browser extension payloads',
        () async {
      final received = <QuotaWindowState>[];
      final server = LoopbackReceiverServer(
        bearerToken: 'loop-tok-42',
        port: 0,
        onSnapshots: received.addAll,
      );
      await server.start();
      addTearDown(server.stop);

      final statusResp = await sendRaw(
        port: server.port,
        method: 'POST',
        path: '/ingest/statusline',
        headers: const <String, String>{
          'authorization': 'Bearer loop-tok-42',
          'content-type': 'application/json',
          'x-quotapulse-subscription-id': 'sub_claude_max',
        },
        body: jsonEncode(<String, dynamic>{
          'rate_limits': <String, dynamic>{
            'five_hour': <String, dynamic>{
              'used_percentage': 27.5,
              'resets_at': 1797696000,
            },
            'seven_day': <String, dynamic>{
              'used_percentage': 61.0,
              'resets_at': 1798128000,
            },
          },
        }),
      );
      expect(statusResp.statusCode, 200);
      expect(received, hasLength(2));
      expect(received.first.subscriptionId, 'sub_claude_max');
      expect(received.first.provenance, Provenance.officialCli);

      final extResp = await sendRaw(
        port: server.port,
        method: 'POST',
        path: '/ingest/extension',
        headers: const <String, String>{
          'authorization': 'Bearer loop-tok-42',
          'origin': 'chrome-extension://quotapulseext',
          'content-type': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'subscriptionId': 'sub_cursor',
          'windows': <Map<String, dynamic>>[
            <String, dynamic>{
              'windowKey': 'monthly',
              'usedPercent': 48.0,
              'resetsAt': '2027-01-01T00:00:00.000Z',
              'provenance': 'official_cli', // Must be forced to browser_ext!
            },
          ],
        }),
      );
      expect(extResp.statusCode, 200);
      expect(received, hasLength(3));
      expect(received.last.subscriptionId, 'sub_cursor');
      expect(received.last.provenance, Provenance.browserExt);

      // Forbidden keys rejected with 400
      final badExtResp = await sendRaw(
        port: server.port,
        method: 'POST',
        path: '/ingest/extension',
        headers: const <String, String>{
          'authorization': 'Bearer loop-tok-42',
          'content-type': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'subscriptionId': 'sub_cursor',
          'cookie': 'session=leak',
        }),
      );
      expect(badExtResp.statusCode, 400);

      // Oversized payload rejected with 413
      final bigServer = LoopbackReceiverServer(
        bearerToken: 'loop-tok-42',
        port: 0,
        maxBodyBytes: 64,
        onSnapshots: received.addAll,
      );
      await bigServer.start();
      addTearDown(bigServer.stop);

      final tooBigResp = await sendRaw(
        port: bigServer.port,
        method: 'POST',
        path: '/ingest/extension',
        headers: const <String, String>{
          'authorization': 'Bearer loop-tok-42',
          'content-type': 'application/json',
        },
        body: '{"subscriptionId":"${'x' * 120}"}',
      );
      expect(tooBigResp.statusCode, 413);
    });
  });

  group('Desktop CLI Collectors (Review Focus #5)', () {
    final now = DateTime.utc(2026, 12, 19, 12, 0, 0);

    test('ClaudeStatusLineAdapter parses partial payload (only five_hour)', () {
      final result = ClaudeStatusLineAdapter.parse(
        <String, dynamic>{
          'rate_limits': <String, dynamic>{
            'five_hour': <String, dynamic>{
              'used_percentage': 55.25,
              'resets_at': 1797696000,
            },
          },
        },
        subscriptionId: 'sub_claude',
        capturedAtUtc: now,
      );

      expect(result.isOk, isTrue);
      expect(result.windows, hasLength(1));
      expect(result.windows.first.windowKey, 'five_hour');
      expect(result.windows.first.usedPercent, 55.25);
      expect(result.windows.first.provenance, Provenance.officialCli);
      expect(
        result.windows.first.resetsAt,
        DateTime.fromMillisecondsSinceEpoch(1797696000 * 1000, isUtc: true),
      );
    });

    test('ClaudeStatusLineAdapter returns error on malformed input & generates hook',
        () {
      final bad = ClaudeStatusLineAdapter.parse(
        const <String, dynamic>{'rate_limits': <String, dynamic>{}},
        subscriptionId: 'sub_claude',
        capturedAtUtc: now,
      );
      expect(bad.isError, isTrue);
      expect(bad.windows, isEmpty);

      final hook = ClaudeStatusLineAdapter.generateHookScript(
        port: 47821,
        bearerToken: 'tok_abc',
        subscriptionId: 'sub_claude',
      );
      expect(hook, contains('http://127.0.0.1:47821/ingest/statusline'));
      expect(hook, contains('Authorization: Bearer tok_abc'));
    });

    test('CodexRpcAdapter parses windows and degrades gracefully on errors',
        () async {
      const adapter = CodexRpcAdapter();
      final parsed = CodexRpcAdapter.parseRateLimits(
        <String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'result': <String, dynamic>{
            'rate_limits': <String, dynamic>{
              'primary_window': <String, dynamic>{
                'used_percent': 31.0,
                'reset_at': 1797696000,
              },
              'secondary_window': <String, dynamic>{
                'used_percent': 72.5,
                'reset_at': 1798128000,
              },
            },
          },
        },
        subscriptionId: 'sub_codex',
        capturedAtUtc: now,
      );
      expect(parsed.isOk, isTrue);
      expect(parsed.windows, hasLength(2));
      expect(parsed.windows.first.windowKey, 'five_hour');
      expect(parsed.windows.last.windowKey, 'weekly');

      final missingBinaryRunner = _FakeProcessRunner(
        (_) => throw const ProcessException('codex', <String>[], 'Not found', 2),
      );
      final skipped1 = await adapter.probe(
        missingBinaryRunner,
        subscriptionId: 'sub_codex',
        nowUtc: now,
      );
      expect(skipped1.isSkipped, isTrue);

      final exit127Runner = _FakeProcessRunner(
        (_) async => const ProcessRunResult(
          exitCode: 127,
          stdout: '',
          stderr: 'command not found',
        ),
      );
      final skipped2 = await adapter.probe(
        exit127Runner,
        subscriptionId: 'sub_codex',
        nowUtc: now,
      );
      expect(skipped2.isSkipped, isTrue);

      final malformedRunner = _FakeProcessRunner(
        (_) async => const ProcessRunResult(
          exitCode: 0,
          stdout: 'not-valid-json{{{',
          stderr: '',
        ),
      );
      final err = await adapter.probe(
        malformedRunner,
        subscriptionId: 'sub_codex',
        nowUtc: now,
      );
      expect(err.isError, isTrue);
    });

    test('AntigravityCliAdapter parses model groups and handles missing agy',
        () async {
      const adapter = AntigravityCliAdapter();
      final parsed = AntigravityCliAdapter.parseUsageJson(
        <String, dynamic>{
          'modelGroups': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'gemini_pro',
              'five_hour': <String, dynamic>{
                'usedPercent': 40.0,
                'resetsAt': '2026-12-19T17:00:00.000Z',
              },
              'weekly': <String, dynamic>{
                'usedPercent': 65.0,
                'resetsAt': '2026-12-26T00:00:00.000Z',
              },
            },
          ],
        },
        subscriptionId: 'sub_agy',
        capturedAtUtc: now,
      );
      expect(parsed.isOk, isTrue);
      expect(parsed.windows, hasLength(2));
      expect(parsed.windows.first.provenance, Provenance.officialCli);

      final exit127 = _FakeProcessRunner(
        (_) async => const ProcessRunResult(
          exitCode: 127,
          stdout: '',
          stderr: 'agy: command not found',
        ),
      );
      final skipped = await adapter.probe(
        exit127,
        subscriptionId: 'sub_agy',
        nowUtc: now,
      );
      expect(skipped.isSkipped, isTrue);

      final invalidJson = _FakeProcessRunner(
        (_) async => const ProcessRunResult(
          exitCode: 0,
          stdout: 'broken stdout',
          stderr: '',
        ),
      );
      final err = await adapter.probe(
        invalidJson,
        subscriptionId: 'sub_agy',
        nowUtc: now,
      );
      expect(err.isError, isTrue);
    });
  });

  group('Official API Adapters', () {
    final now = DateTime.utc(2026, 12, 19, 12, 0, 0);

    test('GitHubCopilotBillingAdapter maps usageItems + includedCredits',
        () async {
      final result = GitHubCopilotBillingAdapter.parseUsageJson(
        <String, dynamic>{
          'timePeriod': <String, dynamic>{'year': 2026, 'month': 12},
          'usageItems': <Map<String, dynamic>>[
            <String, dynamic>{'product': 'Copilot', 'grossQuantity': 450.0},
            <String, dynamic>{'product': 'Copilot', 'grossQuantity': 300.0},
          ],
        },
        subscriptionId: 'sub_copilot',
        includedCredits: 1500.0,
        capturedAtUtc: now,
      );

      expect(result.isOk, isTrue);
      expect(result.windows, hasLength(1));
      final win = result.windows.first;
      expect(win.provenance, Provenance.officialApi);
      expect(win.windowKey, 'monthly');
      expect(win.usedCredits, 750.0);
      expect(win.totalCredits, 1500.0);
      expect(win.usedPercent, 50.0);
      // Verify output JSON is completely clean for SyncClient
      expect(() => assertNoForbiddenKeys(win.toJson()), returnsNormally);
    });

    test('SpendCapAdminAdapter maps OpenAI Org, Anthropic Admin, and Grok Teams',
        () {
      final openAi = SpendCapAdminAdapter.parseCostJson(
        provider: AdminProvider.openAiOrg,
        payload: <String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'results': <Map<String, dynamic>>[
                <String, dynamic>{
                  'amount': <String, dynamic>{'value': 60.0, 'currency': 'usd'},
                },
                <String, dynamic>{
                  'amount': <String, dynamic>{'value': 40.0, 'currency': 'usd'},
                },
              ],
            },
          ],
        },
        subscriptionId: 'sub_openai_org',
        monthlyBudgetUsd: 400.0,
        capturedAtUtc: now,
      );
      expect(openAi.isOk, isTrue);
      expect(openAi.windows.first.provenance, Provenance.officialApi);
      expect(openAi.windows.first.usedCredits, 100.0);
      expect(openAi.windows.first.totalCredits, 400.0);
      expect(openAi.windows.first.usedPercent, 25.0);

      final anthropic = SpendCapAdminAdapter.parseCostJson(
        provider: AdminProvider.anthropicAdmin,
        payload: <String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'results': <Map<String, dynamic>>[
                <String, dynamic>{'amount_usd': 150.0},
              ],
            },
          ],
        },
        subscriptionId: 'sub_anth_admin',
        monthlyBudgetUsd: 500.0,
        capturedAtUtc: now,
      );
      expect(anthropic.isOk, isTrue);
      expect(anthropic.windows.first.usedPercent, 30.0);

      final grok = SpendCapAdminAdapter.parseCostJson(
        provider: AdminProvider.grokBuildTeams,
        payload: const <String, dynamic>{'total_spend_usd': 75.0},
        subscriptionId: 'sub_grok_team',
        monthlyBudgetUsd: 300.0,
        capturedAtUtc: now,
      );
      expect(grok.isOk, isTrue);
      expect(grok.windows.first.usedPercent, 25.0);

      final poolSnapshot = SpendCapAdminAdapter.toTeamPoolSnapshot(
        provider: AdminProvider.openAiOrg,
        window: openAi.windows.first,
        poolLabel: 'Core Eng Pool',
      );
      expect(() => assertNoForbiddenKeys(poolSnapshot.toJson()), returnsNormally);
      expect(poolSnapshot.usedUsd, 100.0);
      expect(poolSnapshot.budgetUsd, 400.0);
    });

    test('official API fetch keeps keys strictly on outbound provider headers',
        () async {
      final capturedHeaders = <Map<String, String>>[];
      final transport = CallbackHttpTransport((req) async {
        capturedHeaders.add(req.headers);
        if (req.uri.host == 'api.github.com') {
          return HttpTransportResponse(
            statusCode: 200,
            headers: const <String, String>{},
            body: jsonEncode(<String, dynamic>{
              'usageItems': <Map<String, dynamic>>[
                <String, dynamic>{'grossQuantity': 150.0},
              ],
            }),
          );
        }
        return HttpTransportResponse(
          statusCode: 200,
          headers: const <String, String>{},
          body: jsonEncode(<String, dynamic>{'total_spend_usd': 50.0}),
        );
      });

      const ghAdapter = GitHubCopilotBillingAdapter();
      final ghRes = await ghAdapter.fetch(
        transport: transport,
        endpoint: Uri.parse(
          'https://api.github.com/users/alice/settings/billing/premium_request/usage',
        ),
        githubPat: 'ghp_super_secret',
        subscriptionId: 'sub_gh',
        includedCredits: 1500.0,
        nowUtc: now,
      );
      expect(ghRes.isOk, isTrue);
      expect(ghRes.windows.first.usedPercent, 10.0);
      expect(capturedHeaders.first['authorization'], 'Bearer ghp_super_secret');
      expect(jsonEncode(ghRes.windows.first.toJson()), isNot(contains('ghp_')));

      const adminAdapter = SpendCapAdminAdapter();
      final anthRes = await adminAdapter.fetch(
        provider: AdminProvider.anthropicAdmin,
        transport: transport,
        endpoint: Uri.parse(
          'https://api.anthropic.com/v1/organizations/cost_report',
        ),
        adminApiKey: 'sk-ant-admin-secret',
        subscriptionId: 'sub_anth',
        monthlyBudgetUsd: 250.0,
        nowUtc: now,
      );
      expect(anthRes.isOk, isTrue);
      expect(anthRes.windows.first.usedPercent, 20.0);
      expect(capturedHeaders.last['x-api-key'], 'sk-ant-admin-secret');
      expect(
        jsonEncode(anthRes.windows.first.toJson()),
        isNot(contains('sk-ant-')),
      );
    });
  });

  group('Fix Round 1 Regressions', () {
    Future<HttpTransportResponse> postLoopback({
      required int port,
      required String path,
      required Map<String, dynamic> payload,
      String token = 'fix-r1-tok',
    }) async {
      final transport = DartIoHttpTransport();
      try {
        return await transport.send(
          method: 'POST',
          uri: Uri.parse('http://127.0.0.1:$port$path'),
          headers: <String, String>{
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
          body: jsonEncode(payload),
        );
      } finally {
        transport.close();
      }
    }

    test('Fix #1: /ingest/extension supports providerId, top-level capturedAt & 400 on non-strings',
        () async {
      final received = <QuotaWindowState>[];
      final server = LoopbackReceiverServer(
        bearerToken: 'fix-r1-tok',
        port: 0,
        resolveSubscriptionId: (providerId) => 'sub_$providerId',
        onSnapshots: received.addAll,
      );
      await server.start();
      addTearDown(server.stop);

      final res = await postLoopback(
        port: server.port,
        path: '/ingest/extension',
        payload: <String, dynamic>{
          'providerId': 'cursor',
          'provenance': 'browser_ext',
          'capturedAt': '2026-12-19T14:30:00.000Z',
          'windows': <Map<String, dynamic>>[
            <String, dynamic>{
              'windowKey': 'monthly',
              'usedPercent': 62.0,
              'resetsAt': '2027-01-01T00:00:00.000Z',
            },
          ],
        },
      );
      expect(res.statusCode, 200);
      expect(received, hasLength(1));
      expect(received.first.subscriptionId, 'sub_cursor');
      expect(received.first.provenance, Provenance.browserExt);
      expect(received.first.capturedAt, DateTime.utc(2026, 12, 19, 14, 30));

      final badTop = await postLoopback(
        port: server.port,
        path: '/ingest/extension',
        payload: const <String, dynamic>{
          'subscriptionId': 123,
          'windowKey': 'monthly',
          'usedPercent': 10,
        },
      );
      expect(badTop.statusCode, 400);

      final badItem = await postLoopback(
        port: server.port,
        path: '/ingest/extension',
        payload: <String, dynamic>{
          'providerId': 'cursor',
          'windows': <Map<String, dynamic>>[
            const <String, dynamic>{'windowKey': 42, 'usedPercent': 10},
          ],
        },
      );
      expect(badItem.statusCode, 400);

      final badStatusSub = await postLoopback(
        port: server.port,
        path: '/ingest/statusline',
        payload: const <String, dynamic>{
          'subscriptionId': 999,
          'rate_limits': <String, dynamic>{},
        },
      );
      expect(badStatusSub.statusCode, 400);
    });

    test('Fix #2: /ingest/statusline allows benign *_tokens metadata outside rate_limits',
        () async {
      final received = <QuotaWindowState>[];
      final server = LoopbackReceiverServer(
        bearerToken: 'fix-r1-tok',
        port: 0,
        onSnapshots: received.addAll,
      );
      await server.start();
      addTearDown(server.stop);

      final realistic = await postLoopback(
        port: server.port,
        path: '/ingest/statusline',
        payload: <String, dynamic>{
          'model': <String, dynamic>{'id': 'claude-opus-4-6'},
          'context_window': <String, dynamic>{
            'total_input_tokens': 15234,
            'total_output_tokens': 4120,
            'current_usage': <String, dynamic>{
              'cache_read_input_tokens': 9000,
            },
          },
          'rate_limits': <String, dynamic>{
            'five_hour': <String, dynamic>{
              'used_percentage': 18.5,
              'resets_at': 1797696000,
            },
            'seven_day': <String, dynamic>{
              'used_percentage': 44.0,
              'resets_at': 1798128000,
            },
          },
        },
      );
      expect(realistic.statusCode, 200);
      expect(received, hasLength(2));

      final poisonedLimits = await postLoopback(
        port: server.port,
        path: '/ingest/statusline',
        payload: <String, dynamic>{
          'rate_limits': <String, dynamic>{
            'five_hour': <String, dynamic>{
              'used_percentage': 10.0,
              'apiKey': 'sk-leak',
            },
          },
        },
      );
      expect(poisonedLimits.statusCode, 400);
      expect(poisonedLimits.body, contains('FORBIDDEN_KEY'));
    });

    test('Fix #3: JsonFileQuotaStore concurrent startup load & write failure recovery',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('qp_r1_store_');
      addTearDown(() async {
        if (tmpDir.existsSync()) await tmpDir.delete(recursive: true);
      });

      final now = DateTime.utc(2026, 12, 19, 15, 0);
      final filePath = '${tmpDir.path}/store.json';
      final seed = JsonFileQuotaStore(filePath);
      await seed.upsertSubscription(
        Subscription(
          id: 'sub_existing',
          providerId: 'claude',
          tierId: 'pro',
          updatedAt: now,
        ),
      );

      // Fresh instance with concurrent startup reads & write
      final fresh = JsonFileQuotaStore(filePath);
      final results = await Future.wait<Object?>(<Future<Object?>>[
        fresh.listSubscriptions(),
        fresh.upsertSubscription(
          Subscription(
            id: 'sub_new',
            providerId: 'openai_codex',
            tierId: 'plus',
            updatedAt: now,
          ),
        ),
      ]);
      expect((results.first as List<Subscription>).map((s) => s.id),
          contains('sub_existing'));
      final afterConcurrent = await JsonFileQuotaStore(filePath).listSubscriptions();
      expect(
        afterConcurrent.map((s) => s.id).toSet(),
        <String>{'sub_existing', 'sub_new'},
      );

      // Poisoning test: block parent dir with a regular file, fail once, then recover
      final blocker = File('${tmpDir.path}/blocked_parent');
      await blocker.writeAsString('not a dir');
      final blockedStore = JsonFileQuotaStore('${blocker.path}/store.json');
      await expectLater(
        () => blockedStore.upsertSubscription(
          Subscription(
            id: 'sub_fail',
            providerId: 'claude',
            tierId: 'pro',
            updatedAt: now,
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );

      await blocker.delete();
      await blockedStore.upsertSubscription(
        Subscription(
          id: 'sub_recovered',
          providerId: 'claude',
          tierId: 'max',
          updatedAt: now,
        ),
      );
      final recovered =
          await JsonFileQuotaStore('${blocker.path}/store.json').listSubscriptions();
      expect(recovered.map((s) => s.id), contains('sub_recovered'));
    });

    test('Fix #4: CodexRpcAdapter.probe passes read-only flags & JSON-RPC stdin',
        () async {
      const adapter = CodexRpcAdapter();
      final runner = _FakeProcessRunner(
        (_) async => ProcessRunResult(
          exitCode: 0,
          stdout: jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 1,
            'result': <String, dynamic>{
              'rate_limits': <String, dynamic>{
                'primary_window': <String, dynamic>{
                  'used_percent': 20.0,
                  'reset_at': 1797696000,
                },
              },
            },
          }),
          stderr: '',
        ),
      );

      final res = await adapter.probe(
        runner,
        subscriptionId: 'sub_codex',
        nowUtc: DateTime.utc(2026, 12, 19, 15, 0),
      );
      expect(res.isOk, isTrue);
      expect(
        runner.lastArguments,
        const <String>['-s', 'read-only', '-a', 'never', 'app-server'],
      );
      expect(
        runner.lastStdinPayload,
        '{"jsonrpc":"2.0","id":1,"method":"account/rateLimits/read","params":{}}\n',
      );
    });

    test(
      'Fix #5: DartIoProcessRunner handles timeout and early exit cleanly',
      () async {
        const runner = DartIoProcessRunner();
        final quick = await runner.run(
          '/bin/sh',
          const <String>['-c', 'exit 0'],
          stdinPayload: 'ignored-input\n',
          timeout: const Duration(seconds: 2),
        );
        expect(quick.exitCode, 0);

        await expectLater(
          () => runner.run(
            '/bin/sh',
            const <String>['-c', 'sleep 2'],
            timeout: const Duration(milliseconds: 80),
          ),
          throwsA(isA<TimeoutException>()),
        );
      },
      skip: Platform.isWindows ? 'POSIX /bin/sh required' : false,
    );

    test(
      'loopback extension ingestion preserves Lovable rolloverMonths and suppresses anti_waste alerts',
      () async {
        final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);
        const lovableCatalog = ProviderCatalog(
          schemaVersion: '1.0.0',
          updatedAt: '2026-12-19',
          providers: <ProviderSpec>[
            ProviderSpec(
              id: 'lovable',
              name: 'Lovable',
              category: ProviderCategory.generalAgent,
              usageUrl: 'https://lovable.dev/',
              supportedSources: <Provenance>[
                Provenance.browserExt,
                Provenance.manualClock,
              ],
              tiers: <TierSpec>[
                TierSpec(
                  id: 'pro',
                  name: 'Pro',
                  monthlyPriceUsd: 25,
                  currency: 'USD',
                  windows: <WindowRule>[
                    WindowRule(
                      windowKey: 'monthly',
                      windowType: WindowType.monthlyBillingDay,
                      rolloverMonths: 1,
                      unit: QuotaUnit.credits,
                    ),
                  ],
                ),
              ],
            ),
          ],
        );

        final controller = AppController(
          store: InMemoryQuotaStore(),
          catalog: lovableCatalog,
          clock: () => fixedNow,
          enableTicker: false,
        );
        await controller.initialize();
        final sub = await controller.addSubscription(
          providerId: 'lovable',
          tierId: 'pro',
        );
        await controller.toggleLoopbackServer(port: 0);
        addTearDown(controller.dispose);

        final transport = DartIoHttpTransport();
        addTearDown(transport.close);
        final res = await transport.send(
          method: 'POST',
          uri: Uri.parse(
            'http://127.0.0.1:${controller.loopbackPort}/ingest/extension',
          ),
          headers: <String, String>{
            'authorization': 'Bearer ${controller.loopbackToken}',
            'content-type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{
            'providerId': 'lovable',
            'windows': <Map<String, dynamic>>[
              <String, dynamic>{
                'windowKey': 'monthly',
                'usedPercent': 15.0,
                'resetsAt':
                    fixedNow.add(const Duration(hours: 2)).toIso8601String(),
              },
            ],
          }),
        );
        expect(res.statusCode, 200);

        final win = controller
            .windowsFor(sub.id)
            .firstWhere((w) => w.windowKey == 'monthly');
        expect(win.provenance, Provenance.browserExt);
        expect(win.usedPercent, 15.0);
        expect(win.rolloverMonths, 1);

        final alerts = controller.alertsFor(sub, win);
        expect(alerts.where((a) => a.type == AlertType.antiWaste), isEmpty);
      },
    );
  });
}

class _FakeProcessRunner implements ProcessRunner {
  _FakeProcessRunner(this._handler);

  final Future<ProcessRunResult> Function(String executable) _handler;
  List<String>? lastArguments;
  String? lastStdinPayload;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> arguments, {
    Duration? timeout,
    String? stdinPayload,
  }) {
    lastArguments = arguments;
    lastStdinPayload = stdinPayload;
    return _handler(executable);
  }
}
