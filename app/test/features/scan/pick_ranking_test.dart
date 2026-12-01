import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/scan/application/pick_ranking.dart';

final _now = DateTime.utc(2026, 11, 30);
const _here = (lat: 12.9716, lon: 77.5946);
final _cell = encodeGeohash(_here.lat, _here.lon);

Dog _dog(String id, {String owner = 'someone', String status = 'active'}) => Dog(
      id: id,
      name: id,
      status: status,
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: owner,
      approxGeohash: _cell,
    );

/// A pin [metres] north of here.
MapPin _pin(String id, double metres, {int precision = kPinPrecision}) => MapPin(
      dogId: id,
      cell: encodeGeohash(_here.lat + metres / 111195, _here.lon,
          precision: precision),
      kind: DogKind.street,
      name: id,
      seenAt: _now,
    );

List<String> _rank({
  required Map<String, double> pins,
  List<Dog>? dogs,
  Map<String, double?>? scores,
  List<ScanCandidate> candidates = const [],
  ScanBand? band,
  ({double lat, double lon})? here = _here,
  double accuracy = 0,
  List<MapPin>? pinList,
  Map<String, DateTime> metAt = const {},
  String seed = 'scan1',
}) {
  final all = dogs ?? [for (final id in pins.keys) _dog(id)];
  return [
    for (final d in rankPickOptions(PickInputs(
      dogs: {for (final d in all) d.id: d},
      areaScores: {
        for (final e in (scores ?? {for (final d in all) d.id: null}).entries)
          e.key: (score: e.value, breedAgreement: null),
      },
      candidates: candidates,
      band: band,
      uid: 'me',
      now: _now,
      seed: seed,
      here: here,
      accuracyMetres: accuracy,
      pins: pinList ?? [for (final e in pins.entries) _pin(e.key, e.value)],
      metAt: metAt,
    )))
      d.id,
  ];
}

/// Which of [pins] gets the one place that five dogs right here leave.
String _lastSlot({
  required Map<String, double> pins,
  Map<String, double?> scores = const {},
  Map<String, DateTime> metAt = const {},
  List<MapPin>? pinList,
}) {
  final here = {for (var i = 0; i < 5; i++) 'here$i': 0.0};
  final all = {...here, ...pins};
  return _rank(
    pins: all,
    dogs: [for (final id in all.keys) _dog(id)],
    scores: {
      for (final id in pins.keys) id: scores[id],
      for (final id in here.keys) id: 1.0,
    },
    metAt: metAt,
    pinList: pinList == null
        ? null
        : [...pinList, for (final id in here.keys) _pin(id, 0)],
  ).singleWhere(pins.containsKey);
}

void main() {
  test('the nearest get in', () {
    expect(_rank(pins: {for (var i = 0; i < 9; i++) 'd$i': 60.0 + 100 * i}),
        unorderedEquals(['d0', 'd1', 'd2', 'd3', 'd4', 'd5']));
  });

  test('a perfect visual score does not beat being clearly nearer', () {
    expect(
      _lastSlot(pins: {'lookalike': 900, 'near': 60},
          scores: {'lookalike': 0.99, 'near': 0.4}),
      'near',
    );
  });

  test('every nudge together is still below 400 m versus 60 m', () {
    expect(
      _lastSlot(
        pins: {'loved': 400, 'near': 60},
        scores: {'loved': 1, 'near': 0},
        metAt: {'loved': _now},
      ),
      'near',
    );
  });

  test('the visual score decides between dogs that live side by side', () {
    expect(_lastSlot(pins: {'a': 100, 'b': 100}, scores: {'a': 0.5, 'b': 0.85}),
        'b');
  });

  test('a dog you met recently goes ahead of an equal one', () {
    expect(_lastSlot(pins: {'a': 100, 'b': 100}, metAt: {'b': _now}), 'b');
  });

  group('the shown order', () {
    const ids = ['a', 'b', 'c', 'd', 'e', 'f'];

    test('is the same whatever the scores, distances and meets are', () {
      List<String> order(int turn, {bool met = false, bool scored = true}) =>
          _rank(
            seed: 'scan1',
            pins: {
              for (var i = 0; i < 6; i++)
                ids[(i + turn) % 6]: 40.0 + 200 * i,
            },
            scores: {
              for (var i = 0; i < 6; i++)
                ids[(i + 2 * turn) % 6]: scored ? 0.3 + i / 10 : null,
            },
            metAt: {if (met) ids[turn]: _now},
          );
      final first = order(0);
      expect(first, unorderedEquals(ids));
      for (var turn = 0; turn < 6; turn++) {
        expect(order(turn), first);
        expect(order(turn, met: true, scored: false), first);
      }
    });

    test('is the same for dogs all at 0 m, whoever looks most alike', () {
      List<String> order(String alike) => _rank(
            seed: 'scan1',
            pins: {for (final id in ids) id: 0},
            scores: {for (final id in ids) id: id == alike ? 0.95 : 0.4},
          );
      expect({for (final id in ids) order(id).join()}, hasLength(1));
    });

    test('changes from scan to scan', () {
      expect({
        for (var i = 0; i < 20; i++)
          _rank(seed: 'scan$i', pins: {for (final id in ids) id: 0}).join(),
      }.length, greaterThan(5));
    });

    test('does not say which dog came from elsewhere', () {
      final places = [
        for (var i = 0; i < 60; i++)
          _rank(
            seed: 'scan$i',
            pins: {for (final id in ids) id: 50},
            candidates: [ScanCandidate(dog: _dog('elsewhere'), score: 0.9)],
            band: ScanBand.high,
          ).indexOf('elsewhere'),
      ];
      expect(places.toSet(), {0, 1, 2, 3, 4, 5});
    });
  });

  test('a dog whose person is gone is never offered', () {
    final gone = _dog('gone', owner: '');
    final row = ScanCandidate(dog: gone, score: 0.9);
    expect(_rank(pins: {'gone': 20, 'ok': 100}, dogs: [gone, _dog('ok')]),
        ['ok']);
    expect(
      _rank(pins: {'ok': 100}, candidates: [row], band: ScanBand.high),
      ['ok'],
    );
    expect(
      _rank(
        pins: const {},
        dogs: const [],
        here: null,
        candidates: [row, ScanCandidate(dog: _dog('ok'), score: 0.5)],
      ),
      ['ok'],
    );
  });

  test('the sure dog is the service\'s first row or nobody', () {
    expect(
      _rank(
        pins: {'ok': 100},
        candidates: [ScanCandidate(dog: _dog('second'), score: 0.6, rank: 1)],
        band: ScanBand.high,
      ),
      ['ok'],
    );
  });

  test('at most six, and none beyond the radius', () {
    final ids = _rank(pins: {for (var i = 0; i < 9; i++) 'd$i': 100.0 * i});
    expect(ids, hasLength(kMaxPickOptions));
    expect(_rank(pins: {'gone': kPickRadiusMetres + 300}), isEmpty);
  });

  test('a dog the receipt does not allow is never offered', () {
    expect(
      _rank(pins: {'cut': 20, 'ok': 100}, scores: {'ok': 0.5}),
      ['ok'],
    );
  });

  test('archived dogs and dogs this phone cannot show are left out', () {
    expect(
      _rank(pins: {'a': 10, 'x': 20, 'b': 30}, dogs: [
        _dog('a', status: 'archived'),
        _dog('b'),
      ], scores: {
        'a': null,
        'x': null,
        'b': null,
      }),
      ['b'],
    );
  });

  test('an expired pin does not place its dog', () {
    final old = MapPin(
      dogId: 'old',
      cell: _pin('old', 10).cell,
      kind: DogKind.street,
      name: 'old',
      seenAt: _now.subtract(const Duration(days: 40)),
      expireAt: _now.subtract(const Duration(days: 12)),
    );
    expect(_rank(pins: const {}, dogs: [_dog('old')], pinList: [old]), isEmpty);
  });

  test('a pet with its pin off is offered to its own person only', () {
    expect(
      _rank(pins: {'street': 50}, dogs: [
        _dog('street'),
        _dog('mine', owner: 'me'),
        _dog('theirs'),
      ]),
      unorderedEquals(['street', 'mine']),
    );
  });

  test('a sure dog from elsewhere takes one slot, once', () {
    final elsewhere = ScanCandidate(dog: _dog('elsewhere'), score: 0.9);
    final pins = {for (var i = 0; i < 8; i++) 'd$i': 50.0 * (i + 1)};
    final ids = _rank(
        pins: pins, candidates: [elsewhere], band: ScanBand.high);
    expect(ids, hasLength(kMaxPickOptions));
    expect(ids.where((id) => id == 'elsewhere'), hasLength(1));
    expect(ids, containsAll(['d0', 'd1', 'd2', 'd3', 'd4']));
    expect(_rank(pins: pins, candidates: [elsewhere], band: ScanBand.mid),
        isNot(contains('elsewhere')));
  });

  test('a sure dog already offered by location is not moved or repeated', () {
    final near = ScanCandidate(dog: _dog('b'), score: 0.95);
    expect(
      _rank(pins: {'a': 20, 'b': 600}, candidates: [near], band: ScanBand.high),
      unorderedEquals(['a', 'b']),
    );
  });

  test('an old wide pin counts from its edge, not its centre', () {
    final wide = _pin('wide', 0, precision: kLegacyPetPinPrecision);
    expect(
      _lastSlot(
        pins: {'wide': 0, 'near': 0},
        pinList: [_pin('near', 150), wide],
      ),
      'wide',
    );
  });

  test('a vague fix takes its error off every distance', () {
    expect(_rank(pins: {'a': 2300}, accuracy: 500), ['a']);
  });

  test('no place: the first six candidates, and no order that is their ranking', () {
    expect(
      {
        for (var i = 0; i < 30; i++)
          _rank(
            seed: 'scan$i',
            pins: const {},
            here: null,
            dogs: const [],
            candidates: [
              for (var d = 0; d < 8; d++)
                ScanCandidate(dog: _dog('d$d'), score: 0.9 - d / 10, rank: d),
            ],
            band: ScanBand.high,
          ).indexOf('d0'),
      },
      {0, 1, 2, 3, 4, 5},
    );
    expect(
      _rank(
        pins: const {},
        here: null,
        dogs: const [],
        candidates: [
          for (var d = 0; d < 8; d++)
            ScanCandidate(dog: _dog('d$d'), score: 0.9 - d / 10, rank: d),
        ],
      ),
      unorderedEquals(['d0', 'd1', 'd2', 'd3', 'd4', 'd5']),
    );
  });
}
