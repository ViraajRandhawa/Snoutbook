// The archive promises "Off the map and out of scans" (F-010 T6), and an
// archived dog keeps its pin, which only its owner may still read.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/supabase_map_pin_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _NoAuth implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late SupabaseMapPinRepository repo;

  setUp(() {
    // What the owner of both dogs is given: row security leaves them their
    // archived dog's pin, so only the question can leave it out.
    final pins = {'moti': 'active', 'kaalu': 'archived'};
    final client = sb.SupabaseClient('https://x.supabase.co', 'anon',
        httpClient: MockClient((req) async {
          final q = req.url.queryParameters;
          final activeOnly = q['dogs.status'] == 'eq.active' &&
              (q['select'] ?? '').contains('dogs!inner(');
          final one = q['dog_id']?.replaceFirst('eq.', '');
          return http.Response(
              jsonEncode([
                for (final MapEntry(key: id, value: status) in pins.entries)
                  if ((one == null || one == id) &&
                      (!activeOnly || status == 'active'))
                    {
                      'dog_id': id,
                      'cell': 'tdr1v9qp',
                      'kind': 'street',
                      'name': id,
                      'thumb': null,
                      'seen_at': '2026-12-20T10:00:00Z',
                    },
              ]),
              200,
              request: req,
              headers: {'content-type': 'application/json'});
        }),
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    addTearDown(client.dispose);
    repo = SupabaseMapPinRepository(
        client,
        AiClient(MockClient((_) async => http.Response('', 500)),
            const EnvConfig(env: AppEnv.dev, aiBaseUrl: ''),
            _NoAuth()));
  });

  test('my archived dog is not on my map (sb49)', () async {
    expect([for (final p in await repo.pinsIn('tdr1v')) p.dogId], ['moti']);
  });

  test('nor among the dogs near me or around a scan (sb49)', () async {
    expect([for (final p in await repo.allPinsIn('tdr1v')) p.dogId], ['moti']);
  });
}
