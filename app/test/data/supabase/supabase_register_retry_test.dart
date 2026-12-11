import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/supabase/supabase_dog_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class _Auth implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'test-token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

Uint8List _jpeg(int shade) => Uint8List.fromList(img.encodeJpg(
    img.Image(width: 64, height: 64)..clear(img.ColorRgb8(shade, shade, shade))));

/// register_dog's answer when a photo id it was given has no object (sb35).
http.Response _notUploaded(String id, http.Request req) => http.Response(
    jsonEncode({
      'code': '23503',
      'details': null,
      'hint': null,
      'message': 'photo $id was not uploaded',
    }),
    409,
    request: req,
    headers: {'content-type': 'application/json'});

http.Response _ok(http.Request req) => http.Response('null', 200,
    request: req, headers: {'content-type': 'application/json'});

void main() {
  late List<http.Request> db;
  late List<http.Request> ai;
  late List<http.Response Function(http.Request)> rpcReplies;
  late SupabaseDogRepository repo;

  List<String> photoIdsOf(http.Request rpc) => [
        for (final p in (jsonDecode(rpc.body) as Map)['p_photos'] as List)
          (p as Map)['id'] as String,
      ];
  List<http.Request> rpcs() =>
      db.where((r) => r.url.path.endsWith('/rpc/register_dog')).toList();
  List<String> puts() => [
        for (final r in ai)
          if (r.method == 'PUT') r.url.pathSegments.last,
      ];

  setUp(() {
    db = [];
    ai = [];
    rpcReplies = [];
    final client = sb.SupabaseClient('https://x.supabase.co', 'anon',
        httpClient: MockClient((req) async {
          db.add(req);
          if (req.url.path.endsWith('/rpc/register_dog')) {
            return rpcReplies.removeAt(0)(req);
          }
          return http.Response('[]', 200,
              request: req,
              headers: {'content-type': 'application/json'});
        }),
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    addTearDown(client.dispose);
    repo = SupabaseDogRepository(
        client,
        AiClient(
            MockClient((req) async {
              ai.add(req);
              return http.Response(
                  req.method == 'PUT' ? '{"held":false}' : '{}', 200);
            }),
            const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
            _Auth()));
  });

  DogDraft draft() => DogDraft(
        details: const DogDetails(name: 'Rex'),
        bodyPhotos: [_jpeg(40), _jpeg(200)],
        dogId: 'dog1',
        uploadedPhotoIds: const ['early1', 'early2'],
        strayDraftIds: const ['removed'],
      );

  test('an early upload gone from the server: every photo is sent again',
      () async {
    rpcReplies = [(r) => _notUploaded('early1', r), _ok];
    expect(await repo.registerDog(draft(), registeredBy: 'me'), 'dog1');

    final calls = rpcs();
    expect(calls, hasLength(2));
    expect(photoIdsOf(calls[0]), ['early1', 'early2']);
    final again = photoIdsOf(calls[1]);
    expect(again, hasLength(2));
    expect(again, isNot(contains('early1')));
    expect(again, isNot(contains('early2')));
    // Only the retry uploads, and exactly the photos it then registers.
    expect(puts(), again);

    // The early uploads are strays now: deleted with the one removed before.
    await pumpEventQueue();
    final removed = db
        .where((r) => r.method == 'DELETE' && r.url.path.contains('/storage/'))
        .map((r) => r.body)
        .join();
    for (final id in ['removed', 'early1', 'early2']) {
      expect(removed, contains('dog1/$id.jpg'));
    }
  });

  DogDraft inlineDraft() => DogDraft(
        details: const DogDetails(name: 'Rex'),
        bodyPhotos: [_jpeg(40), _jpeg(200)],
        dogId: 'dog1',
      );

  http.Response failed(http.Request req) => http.Response(
      jsonEncode({'code': 'XX000', 'details': null, 'hint': null, 'message': 'boom'}),
      500,
      request: req,
      headers: {'content-type': 'application/json'});

  test('a retried Add sends no photo twice and keeps its ids (M2)', () async {
    rpcReplies = [failed, _ok];
    final d = inlineDraft();
    await expectLater(
        repo.registerDog(d, registeredBy: 'me'), throwsA(isA<sb.PostgrestException>()));
    final first = puts();
    expect(first, hasLength(2));

    expect(await repo.registerDog(d, registeredBy: 'me'), 'dog1');
    expect(puts(), first, reason: 'nothing sent again');
    expect(photoIdsOf(rpcs()[1]), first);
  });

  test('a photo marked sent that the server lacks goes again, same id, and '
      'the bar never goes back (M2, L1)', () async {
    rpcReplies = [failed, (r) => _notUploaded('x', r), _ok];
    final d = inlineDraft();
    await expectLater(
        repo.registerDog(d, registeredBy: 'me'), throwsA(isA<sb.PostgrestException>()));
    final first = puts();

    final bar = <int>[];
    expect(
        await repo.registerDog(d,
            registeredBy: 'me', onPhotoSaved: (n, _) => bar.add(n)),
        'dog1');
    expect(puts(), [...first, ...first]);
    expect(photoIdsOf(rpcs()[2]), first);
    for (var i = 1; i < bar.length; i++) {
      expect(bar[i], greaterThanOrEqualTo(bar[i - 1]), reason: '$bar');
    }
  });

  test('a photo sent this time and gone by Register goes again, same id, once',
      () async {
    rpcReplies = [(r) => _notUploaded('x', r), _ok];
    final d = inlineDraft();
    expect(await repo.registerDog(d, registeredBy: 'me'), 'dog1');
    final sent = puts();
    expect(sent, hasLength(4));
    expect(sent.sublist(2), sent.sublist(0, 2));
    expect(photoIdsOf(rpcs()[1]), sent.sublist(0, 2));
  });

  test('a 23503 that is not a missing photo is not retried', () async {
    rpcReplies = [
      (r) => http.Response(
          jsonEncode({'code': '23503', 'details': null, 'hint': null, 'message': 'no such dog'}),
          409,
          request: r,
          headers: {'content-type': 'application/json'}),
    ];
    await expectLater(repo.registerDog(inlineDraft(), registeredBy: 'me'),
        throwsA(isA<sb.PostgrestException>()));
    expect(rpcs(), hasLength(1));
    expect(puts(), hasLength(2));
  });

  test('a second "not uploaded" is not retried again: Add stays the retry',
      () async {
    rpcReplies = [(r) => _notUploaded('early1', r), (r) => _notUploaded('x', r)];
    await expectLater(repo.registerDog(draft(), registeredBy: 'me'),
        throwsA(isA<sb.PostgrestException>()
            .having((e) => e.code, 'code', '23503')));
    expect(rpcs(), hasLength(2));
  });
}
