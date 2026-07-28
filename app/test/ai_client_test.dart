import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';

/// Pins how `/v1/analyze` responses become [ScanResult]s — the app's half of
/// ADR-0019 ("a scan always ends on a dog"). The band → outcome mapping is the
/// one place a weak likeness could be mis-presented as an identification, so it
/// is asserted band by band rather than inferred from the UI.

Dog _dog(String id) => Dog(
  id: id,
  name: 'Dog $id',
  status: 'active',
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
}) {
  final client = MockClient((_) async => http.Response(responseBody, 200));
  final ai = AiClient(
    client,
    const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
    _StubAuthRepository(),
  );
  return ai.identify(photo: Uint8List(0), candidates: known);
}

void main() {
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

  test('a fall-through candidate is never asserted as a confident match',
      () async {
    // The band describes candidate #1. Carrying a `high` band down onto #2
    // would attach one dog's confidence to a different dog — the app claiming
    // "Match found" about an animal the service never claimed (BUG-011).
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

  test('no candidates at all is the only no-match path', () async {
    final result = await _analyze(_body('low', []), known: [_dog('a')]);

    expect(result.outcome, ScanOutcome.noMatch);
    expect(result.matchedDog, isNull);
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
}

class _StubAuthRepository implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'test-token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used here');
}
