import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/supabase/supabase_dog_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _Auth implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

void main() {
  // Realtime's own connection is refused at once instead of reaching out.
  TestWidgetsFlutterBinding.ensureInitialized();

  // More than 50 (sb49): the rest could not be found, restored or deleted.
  test('the archive has every dog of a big account, the latest first', () async {
    final rows = [
      for (var i = 0; i < 60; i++)
        {
          'id': 'dog$i',
          'name': 'Dog $i',
          'status': 'archived',
          'registered_by': 'me',
          'created_at': '2026-11-01T00:00:00Z',
          'archived_at': DateTime.utc(2026, 12).add(Duration(hours: i)).toIso8601String(),
        },
    ];
    // As the database answers: in its own order unless asked for one, and no
    // more rows than asked for.
    final client = sb.SupabaseClient('https://x.supabase.co', 'anon',
        httpClient: MockClient((req) async {
          final q = req.url.queryParameters;
          final latest = (q['order'] ?? '').startsWith('archived_at.desc');
          final sent = (latest ? rows.reversed : rows)
              .take(int.parse(q['limit'] ?? '1000'))
              .toList();
          return http.Response(jsonEncode(sent), 200,
              request: req, headers: {'content-type': 'application/json'});
        }),
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    addTearDown(() => unawaited(client.dispose()));
    final repo = SupabaseDogRepository(
        client,
        AiClient(
            MockClient((_) async => http.Response('{}', 200)),
            const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
            _Auth()));

    final read = Completer<List<Dog>>();
    repo.watchRemovedDogs('me').listen((dogs) {
      if (!read.isCompleted) read.complete(dogs);
    }, onError: read.completeError);
    final dogs = await read.future;

    expect(dogs, hasLength(60));
    expect(dogs.first.id, 'dog59');
  });
}
