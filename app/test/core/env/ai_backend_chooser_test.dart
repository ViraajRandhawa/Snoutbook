// ADR-0032 § (b): the Pi first, Modal when the Pi fails. These pin which Pi
// answers send a request to the fallback (connection error, timeout, 5xx,
// including the Pi's own 503 when it sheds or drains) and which are real
// answers that must not be retried elsewhere (every 4xx), plus how long a
// failed Pi is skipped.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/ai_backend_chooser.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';

const _pi = 'https://pi.example';
const _modal = 'https://modal.example';

class _StubAuth implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'test-token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

void main() {
  late DateTime now;
  late List<http.Request> piSeen;
  late List<http.Request> modalSeen;
  late Future<http.Response> Function(http.Request) piAnswer;
  late AiBackendChooser chooser;
  late AiFailoverClient client;

  setUp(() {
    now = DateTime(2026, 11, 21, 18);
    piSeen = [];
    modalSeen = [];
    piAnswer = (_) async => http.Response('{"ok":true}', 200);
    chooser = AiBackendChooser(clock: () => now);
    client = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: _modal,
      chooser: chooser,
      primaryClient: MockClient((r) {
        piSeen.add(r);
        return piAnswer(r);
      }),
      fallbackClient: MockClient((r) async {
        modalSeen.add(r);
        return http.Response('{"from":"modal"}', 200);
      }),
      timeoutFor: (_) => const Duration(milliseconds: 50),
    );
  });

  Future<http.Response> get(String path) => client.get(Uri.parse('$_pi$path'));

  group('a Pi answer the app keeps', () {
    for (final code in [200, 401, 403, 404, 422]) {
      test('$code is a real answer: no fallback, Pi stays first', () async {
        piAnswer = (_) async => http.Response('{}', code);
        final r = await get('/v1/analyze');
        expect(r.statusCode, code);
        expect(modalSeen, isEmpty);
        expect(client.lastChoice, AiBackend.primary);
        expect(chooser.current, AiBackend.primary);
      });
    }
  });

  group('a Pi failure goes to Modal once, with the same request', () {
    final failures = <String, Future<http.Response> Function(http.Request)>{
      'connection error': (_) async => throw http.ClientException('refused'),
      'timeout': (_) => Completer<http.Response>().future, // never answers
      '500': (_) async => http.Response('{}', 500),
      '502 from the tunnel': (_) async => http.Response('bad gateway', 502),
      '503 SERVER_BUSY (shedding)': (_) async => http.Response(
            '{"error":{"code":"SERVER_BUSY"}}',
            503,
            headers: {'retry-after': '60'},
          ),
      '503 DRAINING': (_) async =>
          http.Response('{"error":{"code":"DRAINING"}}', 503),
    };
    failures.forEach((name, answer) {
      test(name, () async {
        piAnswer = answer;
        final r = await get('/v1/dogs/d1/index?x=1');
        expect(r.statusCode, 200);
        expect(r.body, '{"from":"modal"}');
        expect(piSeen, hasLength(1));
        expect(modalSeen.single.url.toString(), '$_modal/v1/dogs/d1/index?x=1');
        expect(client.lastChoice, AiBackend.fallback);
        expect(chooser.current, AiBackend.fallback);
      });
    });
  });

  test('the fallback gets the same method, headers and body bytes', () async {
    piAnswer = (_) async => http.Response('{}', 503);
    final photo = Uint8List.fromList(List.generate(300, (i) => i % 256));
    final req = http.MultipartRequest('POST', Uri.parse('$_pi/v1/analyze'))
      ..headers['Authorization'] = 'Bearer t'
      ..fields['source'] = 'camera'
      ..files.add(http.MultipartFile.fromBytes('image', photo, filename: 'scan.jpg'));
    await client.send(req);

    final sent = piSeen.single;
    final again = modalSeen.single;
    expect(again.method, 'POST');
    expect(again.headers['Authorization'], 'Bearer t');
    expect(again.headers['content-type'], sent.headers['content-type']);
    expect(again.headers['content-type'], startsWith('multipart/form-data; boundary='));
    expect(again.bodyBytes, sent.bodyBytes);
    expect(again.bodyBytes.length, greaterThan(photo.length));
  });

  group('POST /v1/meets is never sent twice', () {
    Future<http.Response> meet() => client.post(Uri.parse('$_pi/v1/meets'), body: '{"offerId":"o1"}');

    test('a timeout reaches the caller: the Pi may have committed it', () async {
      piAnswer = (_) => Completer<http.Response>().future;
      await expectLater(meet(), throwsA(isA<TimeoutException>()));
      expect(modalSeen, isEmpty);
      expect(chooser.current, AiBackend.fallback, reason: 'the next scan skips the Pi');
    });

    test('a 500 is the answer: no resend', () async {
      piAnswer = (_) async => http.Response('{}', 500);
      expect((await meet()).statusCode, 500);
      expect(modalSeen, isEmpty);
      expect(chooser.current, AiBackend.fallback);
    });

    test('the Pi\'s 503 (it did nothing) goes to Modal', () async {
      piAnswer = (_) async => http.Response('{"error":{"code":"SERVER_BUSY"}}', 503);
      expect((await meet()).body, '{"from":"modal"}');
      expect(modalSeen.single.body, '{"offerId":"o1"}');
    });

    test('a connection error goes to Modal', () async {
      piAnswer = (_) async => throw http.ClientException('refused');
      expect((await meet()).body, '{"from":"modal"}');
    });

    test('a known-down Pi is skipped as usual', () async {
      chooser.markDown();
      expect((await meet()).body, '{"from":"modal"}');
      expect(piSeen, isEmpty);
    });

    test('"Not {name}?" is never sent twice either', () async {
      piAnswer = (_) => Completer<http.Response>().future;
      await expectLater(
          client.post(Uri.parse('$_pi/v1/meets/undo'), body: '{"scanId":"s1"}'),
          throwsA(isA<TimeoutException>()));
      expect(modalSeen, isEmpty);
    });

    test('other writes still fall back on a timeout', () async {
      piAnswer = (_) => Completer<http.Response>().future;
      final r = await client.put(Uri.parse('$_pi/v1/board/me'), body: '{"showName":true}');
      expect(r.body, '{"from":"modal"}');
      final get = await client.get(Uri.parse('$_pi/v1/meets'));
      expect(get.body, '{"from":"modal"}');
    });
  });

  group('photo routes fall back too (ADR-0053)', () {
    test('an upload goes to Modal while the Pi is known down', () async {
      chooser.markDown();
      final r = await client.put(Uri.parse('$_pi/v1/dogs/d1/photos/p1'),
          body: Uint8List.fromList([1, 2, 3]));
      expect(r.body, '{"from":"modal"}');
      expect(piSeen, isEmpty);
      expect(modalSeen.single.url.toString(), '$_modal/v1/dogs/d1/photos/p1');
      expect(modalSeen.single.bodyBytes, [1, 2, 3]);
    });

    test('a Pi failure resends the same photo, check or avatar to Modal', () async {
      piAnswer = (_) async => throw http.ClientException('refused');
      expect(
          (await client.post(Uri.parse('$_pi/v1/images/check'), body: '{"images":[]}'))
              .body,
          '{"from":"modal"}');
      chooser.markUp();
      piAnswer = (_) async => http.Response('{}', 502);
      expect(
          (await client.put(Uri.parse('$_pi/v1/me/avatar'), body: 'x')).body,
          '{"from":"modal"}');
      expect([for (final r in modalSeen) r.body], ['{"images":[]}', 'x']);
    });

    test('a slow upload is not the Pi being down: the timeout reaches the caller', () async {
      piAnswer = (_) => Completer<http.Response>().future;
      await expectLater(client.put(Uri.parse('$_pi/v1/me/avatar'), body: 'x'),
          throwsA(isA<TimeoutException>()));
      expect(modalSeen, isEmpty);
      expect(chooser.current, AiBackend.primary);
    });

    test('the storage cap is the answer, not a reason to try Modal', () async {
      piAnswer = (_) async => http.Response(
          '{"error":{"code":"UPLOADS_UNAVAILABLE","detail":{"reason":"storage_cap"}}}', 503);
      final r = await client.put(Uri.parse('$_pi/v1/dogs/d1/photos/p1'), body: 'x');
      expect(r.statusCode, 503);
      expect(r.body, contains('storage_cap'));
      expect(modalSeen, isEmpty);
      expect(chooser.current, AiBackend.primary);
      piAnswer = (_) async => http.Response('{"error":{"code":"SERVER_BUSY"}}', 503);
      final busy = await client.put(Uri.parse('$_pi/v1/dogs/d1/photos/p1'), body: 'x');
      expect(busy.body, '{"from":"modal"}');
    });

    test('uploads give the Pi 45 s; deletes and the rest the usual 10', () {
      Duration t(String method, String path) =>
          AiFailoverClient.timeoutFor(http.Request(method, Uri.parse('$_pi$path')));
      expect(t('PUT', '/v1/dogs/d1/photos/p1'), AiFailoverClient.photoTimeout);
      expect(t('POST', '/v1/images/check'), AiFailoverClient.photoTimeout);
      expect(t('PUT', '/v1/me/avatar'), AiFailoverClient.photoTimeout);
      expect(t('DELETE', '/v1/dogs/d1/photos/p1'), AiFailoverClient.otherTimeout);
      expect(t('DELETE', '/v1/me/avatar'), AiFailoverClient.otherTimeout);
      expect(t('POST', '/v1/dogs/d1/index'), AiFailoverClient.otherTimeout);
    });
  });

  group('a down Pi is remembered, so scans do not pay its timeout', () {
    test('for 60 s without Retry-After, then the Pi is tried again', () async {
      piAnswer = (_) async => throw http.ClientException('refused');
      await get('/v1/analyze');
      piAnswer = (_) async => http.Response('{}', 200);

      now = now.add(const Duration(seconds: 59));
      await get('/v1/analyze');
      expect(piSeen, hasLength(1), reason: 'skipped while down');
      expect(modalSeen, hasLength(2));

      now = now.add(const Duration(seconds: 2));
      await get('/v1/analyze');
      expect(piSeen, hasLength(2));
      expect(client.lastChoice, AiBackend.primary);
      expect(chooser.current, AiBackend.primary);
    });

    test("for the Pi's own Retry-After when it sheds", () async {
      piAnswer = (_) async =>
          http.Response('{}', 503, headers: {'retry-after': '120'});
      await get('/v1/analyze');
      now = now.add(const Duration(seconds: 119));
      expect(chooser.current, AiBackend.fallback);
      now = now.add(const Duration(seconds: 2));
      expect(chooser.current, AiBackend.primary);
    });

    test('Retry-After is clamped to 10 s .. 5 min', () {
      chooser.markDown(retryAfter: const Duration(seconds: 1));
      now = now.add(const Duration(seconds: 9));
      expect(chooser.current, AiBackend.fallback);
      now = now.add(const Duration(seconds: 2));
      expect(chooser.current, AiBackend.primary);

      chooser.markDown(retryAfter: const Duration(hours: 2));
      now = now.add(const Duration(minutes: 5, seconds: 1));
      expect(chooser.current, AiBackend.primary);
    });

    test('a Pi answer after a failure clears it', () {
      chooser.markDown();
      chooser.markUp();
      expect(chooser.current, AiBackend.primary);
    });
  });

  test('a fallback failure reaches the caller as it is', () async {
    final c = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: _modal,
      chooser: chooser,
      primaryClient: MockClient((_) async => throw http.ClientException('pi')),
      fallbackClient: MockClient((_) async => throw http.ClientException('modal')),
      timeoutFor: (_) => const Duration(milliseconds: 50),
    );
    await expectLater(
      c.get(Uri.parse('$_pi/v1/analyze')),
      throwsA(isA<http.ClientException>().having((e) => e.message, 'message', 'modal')),
    );
  });

  test('Modal that never answers times out too (H2)', () async {
    final c = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: _modal,
      chooser: chooser,
      primaryClient: MockClient((_) async => throw http.ClientException('pi')),
      fallbackClient: MockClient((_) => Completer<http.Response>().future),
      timeoutFor: (_) => const Duration(milliseconds: 50),
      fallbackTimeoutFor: (_) => const Duration(milliseconds: 50),
    );
    await expectLater(
        c.get(Uri.parse('$_pi/v1/analyze')), throwsA(isA<TimeoutException>()));
  });

  test('Modal gets a photo 45 s and anything else 60 s', () {
    Duration t(String method, String path) => AiFailoverClient.fallbackTimeoutFor(
        http.Request(method, Uri.parse('$_pi$path')));
    expect(t('PUT', '/v1/dogs/d/photos/p'), const Duration(seconds: 45));
    expect(t('POST', '/v1/analyze'), const Duration(seconds: 60));
    expect(t('GET', '/v1/healthz'), const Duration(seconds: 60));
  });

  test('with no Modal configured, a slow Pi request has no Modal limit',
      () async {
    final c = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: '',
      chooser: chooser,
      fallbackClient: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('ok', 200);
      }),
      fallbackTimeoutFor: (_) => const Duration(milliseconds: 20),
    );
    expect((await c.get(Uri.parse('$_pi/v1/analyze'))).body, 'ok');
  });

  test('a fallback 5xx is returned, not retried on the Pi', () async {
    final c = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: _modal,
      chooser: chooser,
      primaryClient: MockClient((r) async {
        piSeen.add(r);
        return http.Response('{}', 503);
      }),
      fallbackClient: MockClient((_) async => http.Response('{}', 503)),
    );
    expect((await c.get(Uri.parse('$_pi/v1/analyze'))).statusCode, 503);
    expect(piSeen, hasLength(1));
  });

  test('other URLs and a missing fallback pass straight through', () async {
    await client.get(Uri.parse('https://elsewhere.example/x'));
    expect(piSeen, isEmpty);
    expect(modalSeen.single.url.toString(), 'https://elsewhere.example/x');
    expect(client.lastChoice, isNull);

    final none = AiFailoverClient(
      primaryBase: _pi,
      fallbackBase: '',
      chooser: chooser,
      primaryClient: MockClient((_) async => fail('no Pi path without a fallback')),
      fallbackClient: MockClient((r) async => http.Response(r.url.toString(), 200)),
    );
    expect((await none.get(Uri.parse('$_pi/v1/healthz'))).body, '$_pi/v1/healthz');
  });

  test('the Pi timeouts are set per route and capped at 10 s', () {
    Duration t(String path) =>
        AiFailoverClient.timeoutFor(http.Request('POST', Uri.parse('$_pi$path')));
    expect(t('/v1/healthz'), const Duration(seconds: 3));
    expect(t('/v1/analyze'), const Duration(seconds: 8));
    expect(t('/v1/breed'), const Duration(seconds: 10));
    expect(t('/v1/dogs/d/photos/p/index'), lessThanOrEqualTo(const Duration(seconds: 10)));
  });

  group('through AiClient', () {
    AiClient ai() => AiClient(
          client,
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: _pi, aiFallbackUrl: _modal),
          _StubAuth(),
          () => now,
        );

    test('a shedding Pi: the scan is answered by Modal', () async {
      piAnswer = (_) async => http.Response(
            '{"error":{"code":"SERVER_BUSY","message":"busy"}}',
            503,
            headers: {'retry-after': '60'},
          );
      final c = AiFailoverClient(
        primaryBase: _pi,
        fallbackBase: _modal,
        chooser: chooser,
        primaryClient: MockClient((r) {
          piSeen.add(r);
          return piAnswer(r);
        }),
        fallbackClient: MockClient((r) async {
          modalSeen.add(r);
          return http.Response(
            jsonEncode({
              'error': {'code': 'NO_DOG_DETECTED', 'message': 'no dog'},
            }),
            422,
          );
        }),
      );
      final result = await AiClient(
        c,
        const EnvConfig(env: AppEnv.dev, aiBaseUrl: _pi, aiFallbackUrl: _modal),
        _StubAuth(),
      ).identify(photo: Uint8List(8), candidates: const []);
      expect(result.outcome, ScanOutcome.rejected);
      expect(modalSeen.single.url.path, '/v1/analyze');
      expect(modalSeen.single.headers['Authorization'], 'Bearer test-token');
    });

    test('warmUp pings only the Pi while it is up, so Modal stays asleep', () async {
      ai().warmUp();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(piSeen.single.url.toString(), '$_pi/v1/healthz');
      expect(modalSeen, isEmpty);
    });

    test('warmUp warms Modal once the Pi is known down', () async {
      chooser.markDown();
      ai().warmUp();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(piSeen, isEmpty);
      expect(modalSeen.single.url.toString(), '$_modal/v1/healthz');
    });
  });

  group('EnvConfig.resolve', () {
    test('dev: the Pi first, Modal as the fallback', () {
      final c = EnvConfig.resolve(AppEnv.dev, supabase: true);
      expect(c.aiBaseUrl, 'https://ai.snoutbook.in');
      expect(c.aiFallbackUrl, contains('modal.run'));
    });

    test('a Firebase build gets no fallback: Modal takes Supabase tokens only', () {
      final c = EnvConfig.resolve(AppEnv.dev, supabase: false);
      expect(c.aiBaseUrl, 'https://ai.snoutbook.in');
      expect(c.aiFallbackUrl, isEmpty);
    });

    test('prod: one URL, no fallback (the Pi holds a dev key only)', () {
      final c = EnvConfig.resolve(AppEnv.prod);
      expect(c.aiBaseUrl, isNotEmpty);
      expect(c.aiFallbackUrl, isEmpty);
    });

    test('an AI_BASE_URL override alone means no fallback, as before', () {
      final c = EnvConfig.resolve(AppEnv.dev, baseOverride: 'http://192.168.1.9:8080');
      expect(c.aiBaseUrl, 'http://192.168.1.9:8080');
      expect(c.aiFallbackUrl, isEmpty);
    });

    test('both overrides are taken as given', () {
      final c = EnvConfig.resolve(
        AppEnv.prod,
        baseOverride: 'https://a.example',
        fallbackOverride: 'https://b.example',
      );
      expect((c.aiBaseUrl, c.aiFallbackUrl), ('https://a.example', 'https://b.example'));
    });
  });
}
