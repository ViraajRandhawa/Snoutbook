import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';

/// The warm-up ping wakes the sleeping AI service while the person frames the
/// photo (Modal sleeps after ~2 idle minutes, ADR-0024): unauthenticated,
/// fire-and-forget, at most once per [AiClient.warmUpInterval].

class _NoAuth implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late List<http.Request> seen;
  late DateTime now;

  AiClient client({String base = 'https://ai.example', bool fail = false}) {
    seen = [];
    return AiClient(
      MockClient((request) async {
        seen.add(request);
        if (fail) throw http.ClientException('offline');
        return http.Response('{"status":"ok"}', 200);
      }),
      EnvConfig(env: AppEnv.dev, aiBaseUrl: base),
      _NoAuth(),
      clock: () => now,
    );
  }

  setUp(() => now = DateTime(2026, 11, 16, 12));

  test('pings healthz without a token, at most once per interval', () async {
    final ai = client();
    ai.warmUp();
    ai.warmUp();
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(1));
    expect(seen.single.method, 'GET');
    expect(seen.single.url.toString(), 'https://ai.example/v1/healthz');
    expect(seen.single.headers.containsKey('Authorization'), isFalse);

    now = now.add(AiClient.warmUpInterval - const Duration(seconds: 1));
    ai.warmUp();
    now = now.add(const Duration(seconds: 2));
    ai.warmUp();
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(2));
  });

  test('a failed ping is swallowed', () async {
    client(fail: true).warmUp();
    await Future<void>.delayed(Duration.zero);
    expect(seen, hasLength(1));
  });

  test('no service configured, no ping', () async {
    client(base: '').warmUp();
    await Future<void>.delayed(Duration.zero);
    expect(seen, isEmpty);
  });
}
