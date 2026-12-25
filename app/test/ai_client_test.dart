import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/data/supabase/supabase_dog_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Pins how `/v1/analyze` responses become [ScanResult]s — the app's half of
/// ADR-0019 ("a scan always ends on a dog"). The band → outcome mapping is the
/// one place a weak likeness could be mis-presented as an identification, so it
/// is asserted band by band rather than inferred from the UI.

Dog _dog(String id, {String status = 'active'}) => Dog(
  id: id,
  name: 'Dog $id',
  status: status,
  sex: 'unknown',
  ageBand: 'adult',
  earNotch: 'unsure',
  collar: 'unsure',
  temperamentTags: const [],
  registeredBy: 'someone',
);

String _body(String band, List<(String, double)> candidates) => jsonEncode({
  'detection': {'found': true},
  'match': {
    'band': band,
    'candidates': [
      for (final (id, score) in candidates) {'dogId': id, 'score': score},
    ],
  },
  'pipelineVersion': 'test',
});

Future<ScanResult> _analyze(
  String responseBody, {
  List<Dog> known = const [],
  DogLookup? lookup,
}) {
  final client = MockClient((_) async => http.Response(responseBody, 200));
  final ai = AiClient(
    client,
    const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
    _StubAuthRepository(),
  );
  return ai.identify(photo: Uint8List(0), candidates: known, lookup: lookup);
}

void main() {
  _packBoardTests();
  _confirmationTests();
  _pickTests();

  group('a round-7 scan the service turns down (M14)', () {
    AiClient answering(int status, String body) => AiClient(
          MockClient((_) async => http.Response(body, status)),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
          _StubAuthRepository(),
        );

    test('no dog is a PhotoRejected, not a missing ticket', () async {
      final ai = answering(422, '{"error":{"code":"NO_DOG_DETECTED","message":"x"}}');
      await expectLater(
        ai.labelTicket(photo: Uint8List(1)),
        throwsA(isA<PhotoRejected>()
            .having((e) => e.reason, 'reason', RejectionReason.noDog)),
      );
    });

    test('over a limit: the service’s own words, with and without matching '
        '(sb47)', () async {
      final ai = answering(429,
          '{"error":{"code":"RATE_LIMITED","message":"Try again tomorrow."}}');
      final told = throwsA(isA<ScanLimitException>()
          .having((e) => e.message, 'message', 'Try again tomorrow.'));
      await expectLater(ai.labelTicket(photo: Uint8List(1)), told);
      await expectLater(
          ai.identify(photo: Uint8List(1), candidates: const []), told);
    });

    test('any other refusal is still just no ticket', () async {
      final ai = answering(422, '{"error":{"code":"PHOTO_NOT_ALLOWED","message":"x"}}');
      expect(await ai.labelTicket(photo: Uint8List(1)), isNull);
      expect(await answering(500, 'oops').labelTicket(photo: Uint8List(1)), isNull);
    });
  });

  test('index calls go one at a time, and a 429 waits and tries again (M10)',
      () async {
    final seen = <String>[];
    var busy = 0, most = 0, limited = 1;
    final ai = AiClient(
      MockClient((r) async {
        busy++;
        most = busy > most ? busy : most;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        busy--;
        seen.add(r.url.pathSegments[4]);
        if (r.url.path.contains('/p1/') && limited-- > 0) {
          return http.Response('{"code":"RATE_LIMITED"}', 429);
        }
        return http.Response('{}', 200);
      }),
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      _StubAuthRepository(),
    )..indexPause = (n) => n < 3 ? Duration.zero : null;
    await Future.wait([
      for (final id in ['p1', 'p2', 'p3']) ai.indexPhoto('d', id, 'd/$id.jpg'),
    ]);
    expect(most, 1);
    expect(seen, ['p1', 'p1', 'p2', 'p3']);
  });

  test('an index call still told 429 gives up quietly', () async {
    var calls = 0;
    final ai = AiClient(
      MockClient((_) async {
        calls++;
        return http.Response('{}', 429);
      }),
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      _StubAuthRepository(),
    )..indexPause = (n) => n < 2 ? Duration.zero : null;
    await ai.indexPhoto('d', 'p1', 'd/p1.jpg');
    expect(calls, 3);
  });

  test('high band asserts a match', () async {
    final result = await _analyze(
      _body('high', [('a', 0.91)]),
      known: [_dog('a')],
    );

    expect(result.outcome, ScanOutcome.match);
    expect(result.matchedDog?.id, 'a');
    expect(result.score, 0.91);
  });

  test('mid band asks rather than asserts', () async {
    final result = await _analyze(
      _body('mid', [('a', 0.66)]),
      known: [_dog('a')],
    );

    expect(result.outcome, ScanOutcome.uncertain);
    expect(result.matchedDog?.id, 'a');
  });

  test('low band still returns the closest dog, as a weak likeness', () async {
    // ADR-0019: the old contract emptied `candidates` on low and the client
    // rendered "No match found". A low band now keeps its dog — hedged, not
    // hidden.
    final result = await _analyze(
      _body('low', [('a', 0.31)]),
      known: [_dog('a')],
    );

    expect(result.outcome, ScanOutcome.weak);
    expect(result.matchedDog?.id, 'a');
    expect(result.score, 0.31);
  });

  test('falls through to the best candidate this device actually knows',
      () async {
    // Top-ranked dog is missing locally (stale cache). The scan must land on
    // the service's #2 rather than collapsing to "nobody".
    final result = await _analyze(
      _body('mid', [('unknown-locally', 0.7), ('b', 0.64)]),
      known: [_dog('b')],
    );

    expect(result.outcome, ScanOutcome.uncertain);
    expect(result.matchedDog?.id, 'b');
    expect(result.score, 0.64);
  });

  group('a ranked dog the device list lacks (BUG-040)', () {
    test('is fetched by id and keeps the top band', () async {
      final asked = <String>[];
      final result = await _analyze(
        _body('high', [('old', 0.9), ('b', 0.6)]),
        known: [_dog('b')],
        lookup: (id) async {
          asked.add(id);
          return _dog(id);
        },
      );

      expect(asked, ['old']);
      expect(result.outcome, ScanOutcome.match);
      expect(result.matchedDog?.id, 'old');
      expect(result.others.map((c) => c.dog.id), ['b']);
    });

    test('an archived one stays out, as in the device list', () async {
      final result = await _analyze(
        _body('mid', [('gone', 0.8), ('b', 0.6)]),
        known: [_dog('b')],
        lookup: (id) async => _dog(id, status: 'archived'),
      );

      expect(result.matchedDog?.id, 'b');
    });

    test('a failed fetch falls through as before', () async {
      final result = await _analyze(
        _body('mid', [('x', 0.8), ('b', 0.6)]),
        known: [_dog('b')],
        lookup: (_) async => throw Exception('offline'),
      );

      expect(result.matchedDog?.id, 'b');
    });
  });

  test('a fall-through candidate is never asserted as a confident match',
      () async {
    // The band describes candidate #1. Carrying a `high` band down onto #2
    // would attach one dog's confidence to a different dog — the app claiming
    // "Match found" about an animal the service never claimed (BUG-026).
    final result = await _analyze(
      _body('high', [('unknown-locally', 0.93), ('b', 0.71)]),
      known: [_dog('b')],
    );

    expect(result.outcome, ScanOutcome.uncertain);
    expect(result.band, ScanBand.mid);
    expect(result.matchedDog?.id, 'b');
  });

  test('the top candidate still keeps its high band', () async {
    final result = await _analyze(
      _body('high', [('a', 0.93), ('b', 0.71)]),
      known: [_dog('a'), _dog('b')],
    );

    expect(result.outcome, ScanOutcome.match);
    expect(result.band, ScanBand.high);
    expect(result.matchedDog?.id, 'a');
  });

  test('a fall-through on a low band stays weak, not promoted', () async {
    final result = await _analyze(
      _body('low', [('unknown-locally', 0.4), ('b', 0.33)]),
      known: [_dog('b')],
    );

    expect(result.outcome, ScanOutcome.weak);
    expect(result.band, ScanBand.low);
  });

  test('the other candidates come along, best first, known dogs only',
      () async {
    final result = await _analyze(
      _body('mid', [('a', 0.74), ('ghost', 0.71), ('b', 0.69), ('c', 0.63)]),
      known: [_dog('a'), _dog('b'), _dog('c')],
    );
    expect(result.matchedDog?.id, 'a');
    expect([for (final o in result.others) o.dog.id], ['b', 'c']);
    expect(result.others.first.score, 0.69);
  });

  test('a fall-through keeps only the candidates ranked below it', () async {
    final result = await _analyze(
      _body('mid', [('ghost', 0.8), ('a', 0.7)]),
      known: [_dog('a')],
    );
    expect(result.matchedDog?.id, 'a');
    expect(result.others, isEmpty);
  });

  test('no candidates at all is the only no-match path', () async {
    final result = await _analyze(_body('low', []), known: [_dog('a')]);

    expect(result.outcome, ScanOutcome.noMatch);
    expect(result.matchedDog, isNull);
    // An empty gallery: "nobody has been introduced around here" is true.
    expect(result.serviceHadCandidates, isFalse);
  });

  test('an empty gallery and a stale local list are told apart', () async {
    // BUG-016: both used to render "No dogs to compare with yet", which is a
    // plain falsehood in the second case and pushes the user toward
    // registering a duplicate of a dog that is already known.
    final result = await _analyze(
      _body('mid', [('unknown-locally', 0.7), ('also-unknown', 0.6)]),
      known: [_dog('a')],
    );

    expect(result.outcome, ScanOutcome.noMatch);
    expect(result.serviceHadCandidates, isTrue);
  });

  test('a malformed 200 body fails as an AI-client error, not a crash',
      () async {
    // BUG-022: `jsonDecode` on the 200 path was unguarded, so a truncated body
    // threw FormatException out of the client.
    final client = MockClient((_) async => http.Response('{"detection":', 200));
    final ai = AiClient(
      client,
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      _StubAuthRepository(),
    );

    expect(
      () => ai.identify(photo: Uint8List(0), candidates: const []),
      throwsA(isA<AiClientException>()),
    );
  });

  test('offline with an expired session: a connection error, not "signed out"',
      () async {
    // H9: the token could not be renewed for lack of network.
    final ai = AiClient(
      MockClient((_) async => fail('no request without a token')),
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      _OfflineAuthRepository(),
    );

    await expectLater(
      ai.identify(photo: Uint8List(0), candidates: const []),
      throwsA(isA<AiClientException>().having(
          (e) => e.message, 'message', contains('Check your connection'))),
    );
    // The best-effort calls still give up quietly.
    expect(await ai.suggestBreed([Uint8List(1)]), isNull);
    await ai.indexPhoto('d', 'p', 'path');
  });

  test('quality-gate rejection stays a rejection, not a weak match', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': {'code': 'NO_DOG_DETECTED', 'message': 'no dog'},
        }),
        422,
      ),
    );
    final ai = AiClient(
      client,
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      _StubAuthRepository(),
    );

    final result = await ai.identify(photo: Uint8List(0), candidates: []);

    expect(result.outcome, ScanOutcome.rejected);
    expect(result.rejectionReason, RejectionReason.noDog);
  });

  group('deleteDog (ADR-0030)', () {
    AiClient client(http.Response Function(http.Request) reply,
            {List<http.Request>? seen}) =>
        AiClient(
          MockClient((req) async {
            seen?.add(req);
            return reply(req);
          }),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
          _StubAuthRepository(),
        );

    test('sends an authorised DELETE and reads heldForReview', () async {
      final seen = <http.Request>[];
      final held = await client(
          (_) => http.Response('{"deleted":true,"heldForReview":true}', 200),
          seen: seen).deleteDog('d1');
      expect(held, isTrue);
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.toString(), 'https://ai.example/v1/dogs/d1');
      expect(seen.single.headers['Authorization'], startsWith('Bearer '));
    });

    test('a 404 is "already gone", which is success', () async {
      expect(await client((_) => http.Response('{}', 404)).deleteDog('d1'),
          isFalse);
    });

    test('any other failure throws, so the owner is told', () async {
      expect(client((_) => http.Response('{}', 500)).deleteDog('d1'),
          throwsA(isA<AiClientException>()));
    });

    test('archive drops the dog from search, and a failure stays silent',
        () async {
      final seen = <http.Request>[];
      await client((_) => http.Response('{}', 500), seen: seen)
          .dropFromSearch('d1');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.toString(), 'https://ai.example/v1/dogs/d1/index');
    });

    test('with no AI service configured it throws instead of pretending',
        () async {
      final ai = AiClient(MockClient((_) async => http.Response('{}', 200)),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: ''), _StubAuthRepository());
      expect(ai.deleteDog('d1'), throwsA(isA<AiClientException>()));
    });
  });

  test('an expired token gets one retry with a fresh one, on every call (M18)',
      () async {
    final auth = _RefreshingAuthRepository();
    final seen = <String>[];
    final ai = AiClient(
      MockClient((req) async {
        final token = req.headers['Authorization'];
        seen.add('${req.method} ${req.url.path} $token');
        return token == 'Bearer fresh'
            ? http.Response('{"removed":true}', 200)
            : http.Response('{}', 401);
      }),
      const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
      auth,
    );
    await ai.deletePhoto('d1', 'p1');
    expect(seen, [
      'DELETE /v1/dogs/d1/photos/p1 Bearer old',
      'DELETE /v1/dogs/d1/photos/p1 Bearer fresh',
    ]);
    expect(auth.refreshes, 1);

    // A second 401 is the answer: no loop.
    seen.clear();
    auth.refreshes = 0;
    auth.freshToken = 'still-bad';
    await expectLater(
        ai.deletePhoto('d1', 'p1'), throwsA(isA<AiClientException>()));
    expect(seen, hasLength(2));
    expect(auth.refreshes, 1);
  });

  group('deletePhoto (sb26)', () {
    AiClient client(http.Response Function(http.Request) reply,
            {List<http.Request>? seen}) =>
        AiClient(
          MockClient((req) async {
            seen?.add(req);
            return reply(req);
          }),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
          _StubAuthRepository(),
        );

    test('the dog repository removes a photo through the service',
        () async {
      // A photo doc's delete is the service's job (clients can't delete
      // Storage objects): the repository touches neither Firestore nor
      // Storage, only the one DELETE.
      final seen = <http.Request>[];
      final repo = FirestoreDogRepository(_NoFirestore(), _NoStorage(),
          client((_) => http.Response('{"removed":true}', 200), seen: seen));
      await repo.deletePhoto('d1', 'p1');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/v1/dogs/d1/photos/p1');
      expect(
          FirestoreDogRepository(_NoFirestore(), _NoStorage(),
                  client((_) => http.Response('{}', 500)))
              .deletePhoto('d1', 'p1'),
          throwsA(isA<AiClientException>()));
    });

    test('the Supabase dog repository removes a photo the same way',
        () async {
      // Clients can't delete dog_photos rows on Supabase (migration 1000):
      // the one DELETE to the service, no database call.
      final seen = <http.Request>[];
      final db = sb.SupabaseClient('https://x.supabase.co', 'anon',
          authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
      addTearDown(db.dispose);
      await SupabaseDogRepository(db,
              client((_) => http.Response('{"removed":true}', 200), seen: seen))
          .deletePhoto('d1', 'p1');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/v1/dogs/d1/photos/p1');
    });

    test('sends an authorised DELETE for the photo', () async {
      final seen = <http.Request>[];
      await client((_) => http.Response('{"removed":true}', 200), seen: seen)
          .deletePhoto('d1', 'p1');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.toString(), 'https://ai.example/v1/dogs/d1/photos/p1');
      expect(seen.single.headers['Authorization'], startsWith('Bearer '));
    });

    test('a 404 is "already gone", which is success', () async {
      await client((_) => http.Response('{}', 404)).deletePhoto('d1', 'p1');
    });

    test('a 409 says why the photo was kept', () async {
      http.Response kept(String reason) => http.Response(
          '{"error":{"code":"CONFLICT","message":"m","detail":{"reason":"$reason"}}}',
          409);
      expect(
          client((_) => kept('key_photo')).deletePhoto('d1', 'p1'),
          throwsA(isA<PhotoKeptException>().having(
              (e) => e.reason, 'reason', PhotoKeptReason.keyPhoto)));
      expect(
          client((_) => kept('too_few_photos')).deletePhoto('d1', 'p1'),
          throwsA(isA<PhotoKeptException>().having(
              (e) => e.reason, 'reason', PhotoKeptReason.tooFewPhotos)));
    });

    test('any other failure throws, so the owner is told', () async {
      expect(client((_) => http.Response('{}', 500)).deletePhoto('d1', 'p1'),
          throwsA(isA<AiClientException>()));
    });
  });
}

void _packBoardTests() {
  AiClient ai(MockClient client) => AiClient(
        client,
        const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
        _StubAuthRepository(),
      );

  group('the pack board', () {
    test('a meet the scan earned rides on the result', () async {
      final body = jsonDecode(_body('high', [('a', 0.82)])) as Map<String, dynamic>;
      body['meet'] = {'dogId': 'a', 'points': 15, 'first': true};
      final result = await _analyze(jsonEncode(body), known: [_dog('a')]);
      expect(result.meet?.points, 15);
      expect(result.meet?.first, isTrue);
    });

    test('no meet in the reply, no slip', () async {
      final result =
          await _analyze(_body('high', [('a', 0.82)]), known: [_dog('a')]);
      expect(result.meet, isNull);
    });

    test('a meet for a dog this phone fell past is not shown on another',
        () async {
      final body =
          jsonDecode(_body('high', [('x', 0.82), ('a', 0.7)])) as Map<String, dynamic>;
      body['meet'] = {'dogId': 'x', 'points': 5, 'first': false};
      final result = await _analyze(jsonEncode(body), known: [_dog('a')]);
      expect(result.matchedDog?.id, 'a');
      expect(result.meet, isNull);
    });

    test('"yes, it\'s them" posts the dog and reads the meet', () async {
      late http.Request sent;
      final client = MockClient((r) async {
        sent = r;
        return http.Response(
            jsonEncode({'meet': {'dogId': 'a', 'points': 5, 'first': false}}), 200);
      });
      final meet = await ai(client).confirmMeet('a');
      expect(sent.method, 'POST');
      expect(sent.url.path, '/v1/meets');
      expect(sent.headers['Authorization'], 'Bearer test-token');
      expect(jsonDecode(sent.body), {'dogId': 'a'});
      expect(meet?.points, 5);
    });

    test('a meet names its scan, and one dropped request is sent again (M12)',
        () async {
      final bodies = <Object?>[];
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        if (calls == 1) throw const SocketException('connection reset');
        bodies.add(jsonDecode(r.body));
        return http.Response(jsonEncode({
          'meet': {'dogId': 'a', 'points': 5, 'first': false},
          'dog': null,
        }), 200);
      });
      final answer = await ai(client).confirmPick('a', 'scan-1');
      expect(calls, 2);
      expect(bodies, [
        {'dogId': 'a', 'scanId': 'scan-1'},
      ]);
      expect(answer.meet?.points, 5);

      // Sent twice at most: a second drop is thrown.
      var dropped = 0;
      final gone = MockClient((_) async {
        dropped++;
        throw const SocketException('offline');
      });
      await expectLater(ai(gone).confirmPick('a', 'scan-1'),
          throwsA(isA<AiClientException>().having((e) => e.network, 'network', isTrue)));
      expect(dropped, 2);

      // A refusal is not sent again.
      var refused = 0;
      final no = MockClient((_) async {
        refused++;
        return http.Response('', 500);
      });
      await expectLater(
          ai(no).confirmMeet('a', 'scan-1'), throwsA(isA<AiClientException>()));
      expect(refused, 1);
    });

    test('nothing earned is null, a failure throws', () async {
      final none = MockClient(
          (_) async => http.Response(jsonEncode({'meet': null}), 200));
      expect(await ai(none).confirmMeet('a'), isNull);
      final down = MockClient((_) async => http.Response('', 500));
      expect(() => ai(down).confirmMeet('a'), throwsA(isA<AiClientException>()));
      expect(() => ai(down).refreshBoardName(), throwsA(isA<AiClientException>()));
    });

    test('"Not {name}?" posts the scan and reads whether it was undone',
        () async {
      late http.Request sent;
      final client = MockClient((r) async {
        sent = r;
        return http.Response(
            jsonEncode({'undone': true, 'dogId': 'a', 'points': 15}), 200);
      });
      expect(await ai(client).undoPick('scan1'), isTrue);
      expect(sent.method, 'POST');
      expect(sent.url.path, '/v1/meets/undo');
      expect(sent.headers['Authorization'], 'Bearer test-token');
      expect(jsonDecode(sent.body), {'scanId': 'scan1'});
    });

    test('nothing to undo is false, a failure throws', () async {
      final none = MockClient(
          (_) async => http.Response(jsonEncode({'undone': false}), 200));
      expect(await ai(none).undoPick('scan1'), isFalse);
      final down = MockClient((_) async => http.Response('', 500));
      expect(() => ai(down).undoPick('scan1'), throwsA(isA<AiClientException>()));
    });
  });

  group('photo safety (ADR-0052)', () {
    const refused =
        '{"error":{"code":"PHOTO_NOT_ALLOWED","message":"Not allowed."}}';

    test('uploadPhoto PUTs the JPEG bytes and says whether it was held',
        () async {
      late http.Request sent;
      final ok = MockClient((r) async {
        sent = r;
        return http.Response('{"photoId":"p1","held":false}', 200);
      });
      final jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 1]);
      expect(await ai(ok).uploadPhoto('d1', 'p1', jpeg), isFalse);
      expect(sent.method, 'PUT');
      expect(sent.url.path, '/v1/dogs/d1/photos/p1');
      expect(sent.headers['Content-Type'], 'image/jpeg');
      expect(sent.headers['Authorization'], 'Bearer test-token');
      expect(sent.bodyBytes, jpeg);
      final held = MockClient(
          (_) async => http.Response('{"photoId":"p1","held":true}', 200));
      expect(await ai(held).uploadPhoto('d1', 'p1', jpeg), isTrue);
    });

    test('a refused upload is PhotoNotAllowedException, with the app copy',
        () async {
      final no = MockClient((_) async => http.Response(refused, 422));
      await expectLater(ai(no).uploadPhoto('d1', 'p1', Uint8List(4)),
          throwsA(isA<PhotoNotAllowedException>().having(
              (e) => e.message, 'message', contains("can't be used"))));
    });

    test('uploads off (503 UPLOADS_UNAVAILABLE) are not retried', () async {
      var calls = 0;
      final off = MockClient((_) async {
        calls++;
        return http.Response(
            '{"error":{"code":"UPLOADS_UNAVAILABLE","message":"x"}}', 503);
      });
      await expectLater(ai(off).uploadPhoto('d1', 'p1', Uint8List(4)),
          throwsA(isA<AiClientException>()));
      expect(calls, 1);
    });

    test('checkImages posts the inline images; a refusal throws', () async {
      late http.Request sent;
      final ok = MockClient((r) async {
        sent = r;
        return http.Response('{"ok":true}', 200);
      });
      await ai(ok).checkImages(['aGVybw==', 'dGh1bWI=']);
      expect(sent.url.path, '/v1/images/check');
      expect(jsonDecode(sent.body), {
        'images': ['aGVybw==', 'dGh1bWI=']
      });
      final no = MockClient((_) async => http.Response(refused, 422));
      await expectLater(ai(no).checkImages(['aGVybw==']),
          throwsA(isA<PhotoNotAllowedException>()));
      var asked = false;
      await ai(MockClient((_) async {
        asked = true;
        return http.Response('{}', 500);
      })).checkImages(const []);
      expect(asked, isFalse, reason: 'nothing to check, no call');
    });
  });
}

class _StubAuthRepository implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'test-token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

class _RefreshingAuthRepository implements AuthRepository {
  int refreshes = 0;
  String freshToken = 'fresh';

  @override
  Future<String?> idToken({bool forceRefresh = false}) async {
    if (!forceRefresh) return 'old';
    refreshes++;
    return freshToken;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

class _OfflineAuthRepository implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) =>
      throw const AuthFailure(AuthFailureKind.network);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}

void _confirmationTests() {
  String withTicket(Map<String, Object?> extra) {
    final body = jsonDecode(_body('mid', [('gone', 0.7), ('b', 0.64)]))
        as Map<String, dynamic>;
    (body['match']['candidates'] as List)[1]['breedAgreement'] = 0.4;
    body['breed'] = {
      'top': [
        {'label': 'indie', 'confidence': 0.8},
      ],
    };
    body.addAll(extra);
    return jsonEncode(body);
  }

  group('the confirmation block (ADR-0036)', () {
    test('rides on the result with the shown row\'s rank and breed', () async {
      final r = await _analyze(
        withTicket({
          'confirmation': {'scanId': 's1', 'crop': base64Encode([1, 2, 3])},
        }),
        known: [_dog('b')],
      );
      expect(r.matchedDog?.id, 'b');
      expect(r.rank, 1);
      expect(r.breedAgreement, 0.4);
      expect(r.confirmation?.scanId, 's1');
      expect(r.confirmation?.crop, [1, 2, 3]);
      expect(r.confirmation?.pipelineVersion, 'test');
      expect(r.confirmation?.breedTop3, [
        {'label': 'indie', 'confidence': 0.8},
      ]);
    });

    test('no block, or a broken one, means the app asks nothing', () async {
      for (final extra in <Map<String, Object?>>[
        {},
        {'confirmation': null},
        {'confirmation': {'scanId': 's1'}},
        {'confirmation': {'scanId': 's1', 'crop': '%%%'}},
        {'confirmation': {'scanId': '', 'crop': base64Encode([1])}},
      ]) {
        final r = await _analyze(withTicket(extra), known: [_dog('b')]);
        expect(r.confirmation, isNull, reason: '$extra');
      }
    });
  });
}

void _pickTests() {
  String body(Map<String, Object?> match, {bool model = true}) => jsonEncode({
    'detection': {'found': true},
    'match': {'band': 'low', 'candidates': <Object>[], ...match},
    'pipelineVersion': 'test',
    if (model) 'modelId': 'm1',
  });

  group('the pick (ADR-0038)', () {
    test('asks for it', () async {
      String? sent;
      final ai = AiClient(
        MockClient((r) async {
          sent = r.body;
          return http.Response(body({}), 200);
        }),
        const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
        _StubAuthRepository(),
      );
      await ai.identify(photo: Uint8List(0), candidates: const []);
      expect(sent, matches(RegExp(r'name="pick"\r\n\r\n1')));
    });

    test('reads the area, the guess and the candidates', () async {
      final offer = (await _analyze(
        body({
          'areaScores': [
            {'dogId': 'a', 'score': 0.4, 'breedAgreement': 0.2},
            {'dogId': 'b'},
            {'score': 0.9},
          ],
          'top': {'dogId': 'a', 'score': 0.4},
          'candidates': [
            {'dogId': 'gone', 'score': 0.5},
            {'dogId': 'a', 'score': 0.4},
          ],
        }),
        known: [_dog('a')],
      )).offer!;
      expect(offer.area, {
        'a': (score: 0.4, breedAgreement: 0.2),
        'b': (score: null, breedAgreement: null),
      });
      expect((offer.topDogId, offer.topScore, offer.modelId), ('a', 0.4, 'm1'));
      expect(offer.candidates.single.dog.id, 'a');
      expect(offer.candidates.single.rank, 1, reason: 'the service\'s rank');
      expect(offer.ticket, isNull);
    });

    test('nobody near and no guess is still a round', () async {
      final offer = (await _analyze(body({'areaScores': <Object>[]}))).offer!;
      expect(offer.area, isEmpty);
      expect(offer.areaKnown, isTrue);
      expect(offer.areaTruncated, isFalse);
      expect(offer.topDogId, isNull);
    });

    test('no area list is not an empty one', () async {
      expect((await _analyze(body({}))).offer!.areaKnown, isFalse);
    });

    test('an area with more dogs than the list holds is known to be cut',
        () async {
      final offer = (await _analyze(
              body({'areaScores': <Object>[], 'areaTruncated': true})))
          .offer!;
      expect(offer.areaTruncated, isTrue);
    });

    test('keeps the rows of dogs this phone does not hold', () async {
      final offer = (await _analyze(
        body({
          'candidates': [
            {'dogId': 'unknown', 'score': 0.5, 'breedAgreement': 0.3},
            {'dogId': 'a', 'score': 0.4},
          ],
        }),
        known: [_dog('a')],
      )).offer!;
      expect(offer.rows, {
        'unknown': (score: 0.5, rank: 0, breedAgreement: 0.3),
        'a': (score: 0.4, rank: 1, breedAgreement: null),
      });
      expect(offer.rowOf('unknown')!.rank, 0);
      expect(offer.candidates.map((c) => c.dog.id), ['a']);
    });

    test('a service that knows no picks keeps today\'s result', () async {
      expect((await _analyze(body({}, model: false))).offer, isNull);
    });
  });
}

/// Firestore and Storage that fail any use: deletePhoto must touch neither.
class _NoFirestore extends Fake implements FirebaseFirestore {}

class _NoStorage extends Fake implements FirebaseStorage {}
