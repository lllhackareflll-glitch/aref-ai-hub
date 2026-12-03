import 'dart:convert';
import 'dart:io';

import 'package:aref_ai_hub/council/council_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Builds a mock JSON response that survives non-Latin-1 text. The
/// plain `http.Response(String, ...)` constructor encodes the body as
/// Latin-1 and throws `Invalid argument (string): Contains invalid
/// characters` on Persian text, which failed two tests in CI.
http.Response _jsonResponse(Object value) => http.Response.bytes(
      utf8.encode(jsonEncode(value)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  group('CouncilBackendClient', () {
    test('createSession posts the contract body and returns the id',
        () async {
      String? capturedBody;
      String? capturedPath;
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          capturedPath = request.url.path;
          capturedBody = request.body;
          return http.Response(
            jsonEncode({'sessionId': 'srv-1', 'status': 'running'}),
            200,
          );
        }),
      );

      final created = await client.createSession(
        title: 'موضوع تست',
        message: 'موضوع تست',
        agentIds: ['a1', 'a2'],
        maxRounds: 3,
        tokenBudget: 10000,
      );

      expect(created.sessionId, 'srv-1');
      expect(created.status, 'running');
      expect(capturedPath, '/council/sessions');
      final body =
          jsonDecode(capturedBody!) as Map<String, dynamic>;
      expect(body['title'], 'موضوع تست');
      expect(body['message'], 'موضوع تست');
      expect(body['agentIds'], ['a1', 'a2']);
      expect(body['settings']['maxRounds'], 3);
      expect(body['settings']['tokenBudget'], 10000);
    });

    test('getSession parses messages, votes, summary and tokens',
        () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com/',
        client: MockClient((request) async {
          expect(request.url.path, '/council/sessions/srv-1');
          return _jsonResponse({
              'sessionId': 'srv-1',
              'title': 'موضوع تست',
              'status': 'done',
              'currentRound': 2,
              'messages': [
                {
                  'id': 'm1',
                  'agentId': 'user',
                  'agentName': 'شما',
                  'role': 'user',
                  'content': 'سلام',
                  'round': 1,
                  'type': 'user',
                  'createdAt': '2026-12-02T00:00:00.000Z',
                  'tokensUsed': 10,
                },
                {
                  'id': 'm2',
                  'agentId': 'a1',
                  'agentName': 'پژوهشگر',
                  'role': 'researcher',
                  'content': 'پاسخ',
                  'round': 1,
                  'type': 'agent',
                  'createdAt': '2026-12-02T00:01:00.000Z',
                  'tokensUsed': 20,
                },
                // One corrupt message must be skipped, not fatal.
                {'agentId': 'a2'},
              ],
              'votes': [
                {
                  'agentId': 'a1',
                  'agentName': 'پژوهشگر',
                  'choice': 'a2',
                  'reason': 'بهتر است',
                },
              ],
              'summary': {
                'requestSummary': 'درخواست',
                'research': 'پژوهش',
                'bestSolution': 'راه‌حل',
                'reasons': 'دلایل',
                'dissent': 'اختلاف',
                'risks': 'ریسک',
                'confidence': 'بالا',
                'nextSteps': 'قدم بعد',
              },
              'tokenUsage': {'total': 1234, 'budget': 60000},
              'isArchived': false,
            });
        }),
      );

      final session = await client.getSession('srv-1');

      expect(session.status, 'done');
      expect(session.currentRound, 2);
      expect(session.messages.length, 2);
      expect(session.messages.first.agentId, 'user');
      expect(session.messages.first.content, 'سلام');
      expect(session.votes.length, 1);
      expect(session.votes.first.choice, 'a2');
      expect(session.votes.first.reason, 'بهتر است');
      expect(session.summary, isNotNull);
      expect(session.summary!.bestSolution, 'راه‌حل');
      expect(
        session.summary!.toDisplayText(),
        contains('بهترین راه‌حل:'),
      );
      expect(session.tokenUsage.total, 1234);
      expect(session.tokenUsage.budget, 60000);
      expect(session.isArchived, isFalse);
    });

    test('listSessions parses a bare list and the archived flag',
        () async {
      String? capturedQuery;
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          capturedQuery = request.url.query;
          return _jsonResponse([
              {
                'sessionId': 'srv-1',
                'title': 'الف',
                'status': 'done',
                'currentRound': 1,
                'messages': [],
                'votes': [],
                'summary': null,
                'tokenUsage': {'total': 0, 'budget': 60000},
                'isArchived': true,
              },
            ]);
        }),
      );

      final sessions = await client.listSessions(archived: true);

      expect(capturedQuery, contains('archived=true'));
      expect(sessions.length, 1);
      expect(sessions.first.sessionId, 'srv-1');
      expect(sessions.first.isArchived, isTrue);
    });

    test('sendMessage posts content and cancel returns the status',
        () async {
      final seen = <String>[];
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path.endsWith('/messages')) {
            final body =
                jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['content'], 'ادامه بده');
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response(
            jsonEncode({'status': 'cancelled'}),
            200,
          );
        }),
      );

      await client.sendMessage('srv-1', 'ادامه بده');
      final status = await client.cancelSession('srv-1');

      expect(status, 'cancelled');
      expect(seen, [
        'POST /council/sessions/srv-1/messages',
        'POST /council/sessions/srv-1/cancel',
      ]);
    });

    test('archive and restore hit their endpoints', () async {
      final seen = <String>[];
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          seen.add(request.url.path);
          return http.Response('', 200);
        }),
      );

      await client.archiveSession('srv-1');
      await client.restoreSession('srv-1');

      expect(seen, [
        '/council/sessions/srv-1/archive',
        '/council/sessions/srv-1/restore',
      ]);
    });

    test('getHealth parses provider rows', () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          expect(request.url.path, '/council/health');
          return http.Response(
            jsonEncode({
              'status': 'degraded',
              'version': '0.1.0',
              'providers': [
                {
                  'name': 'groq',
                  'configured': true,
                  'status': 'ok',
                  'dailyUsed': 5,
                  'dailyLimit': 100,
                },
                {
                  'name': 'gemini',
                  'configured': false,
                  'status': 'no_key',
                  'dailyUsed': 0,
                  'dailyLimit': 0,
                },
              ],
            }),
            200,
          );
        }),
      );

      final health = await client.getHealth();

      expect(health.status, 'degraded');
      expect(health.version, '0.1.0');
      expect(health.providers.length, 2);
      expect(health.providers.first.name, 'groq');
      expect(health.providers.first.configured, isTrue);
      expect(health.providers.last.status, 'no_key');
    });

    test('getPendingCode returns the code and null on 404', () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          if (request.url.queryParameters['deviceId'] == 'dev-1') {
            return _jsonResponse({
              'code': 'CB-AAAA-AAAA-0000',
              'deviceId': 'dev-1',
              'plan': '3',
              'expiresAt': '2027-01-03T23:59:59',
              'status': 'pending',
              'createdAt': '2026-12-04T00:00:00',
            });
          }
          return http.Response('no pending council code', 404);
        }),
      );

      final pending = await client.getPendingCode('dev-1');
      expect(pending, isNotNull);
      expect(pending!.code, 'CB-AAAA-AAAA-0000');
      expect(pending.plan, '3');
      expect(pending.expiresAt, DateTime(2027, 1, 3, 23, 59, 59));

      // 404 is the normal "nothing to auto-activate" case, not an error.
      expect(await client.getPendingCode('dev-2'), isNull);
    });

    test('consumePendingCode returns true, false on 404', () async {
      final seen = <String>[];
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((request) async {
          seen.add(request.url.path);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['deviceId'], 'dev-1');
          if (body['code'] == 'CB-AAAA-AAAA-0000') {
            return http.Response(jsonEncode({'ok': true, 'consumed': true}), 200);
          }
          return http.Response('no pending council code', 404);
        }),
      );

      expect(
        await client.consumePendingCode(
            deviceId: 'dev-1', code: 'CB-AAAA-AAAA-0000'),
        isTrue,
      );
      expect(
        await client.consumePendingCode(
            deviceId: 'dev-1', code: 'CB-AAAA-XXXX-0000'),
        isFalse,
      );
      expect(seen, [
        '/council/codes/consume',
        '/council/codes/consume',
      ]);
    });

    test('unreachable backend throws BackendUnavailable', () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient((_) async {
          throw const SocketException('Connection refused');
        }),
      );

      expect(
        () => client.getSession('srv-1'),
        throwsA(isA<BackendUnavailable>()),
      );
    });

    test('server error throws BackendUnavailable', () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient(
            (_) async => http.Response('boom', 500)),
      );

      expect(
        () => client.getHealth(),
        throwsA(isA<BackendUnavailable>()),
      );
    });

    test('malformed JSON throws BackendException, never a crash',
        () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient(
            (_) async => http.Response('{not json', 200)),
      );

      expect(
        () => client.getSession('srv-1'),
        throwsA(isA<BackendException>()),
      );
    });

    test('wrong JSON shape throws BackendException', () async {
      final client = CouncilBackendClient(
        baseUrl: 'https://council.example.com',
        client: MockClient(
            (_) async => http.Response('[1, 2, 3]', 200)),
      );

      expect(
        () => client.getSession('srv-1'),
        throwsA(isA<BackendException>()),
      );
    });
  });
}
