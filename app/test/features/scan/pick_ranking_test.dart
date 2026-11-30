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
      here: here,
      accuracyMetres: accuracy,
      scanCell: _cell,
      pins: pinList ?? [for (final e in pins.entries) _pin(e.key, e.value)],
      metAt: metAt,
    )))
      d.id,
  ];
}

void main() {
  test('nearest pin first', () {
    expect(_rank(pins: {'far': 900, 'near': 60, 'mid': 300}),
        ['near', 'mid', 'far']);
  });

  test('a perfect visual score does not beat being clearly nearer', () {
    expect(
      _rank(pins: {'lookalike': 900, 'near': 60},
          scores: {'lookalike': 0.99, 'near': 0.4}),
      ['near', 'lookalike'],
    );
  });

  test('every nudge together is still below 400 m versus 60 m', () {
    expect(
      _rank(
        pins: {'loved': 400, 'near': 60},
        scores: {'loved': 1, 'near': 0},
        metAt: {'loved': _now},
      ).first,
      'near',
    );
  });

  test('the visual score orders dogs that live side by side', () {
    expect(_rank(pins: {'a': 100, 'b': 100}, scores: {'a': 0.5, 'b': 0.85}),
        ['b', 'a']);
  });

  test('a dog you met recently goes ahead of an equal one', () {
    expect(_rank(pins: {'a': 100, 'b': 100}, metAt: {'b': _now}), ['b', 'a']);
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
      ['street', 'mine'],
    );
  });

  test('a sure dog from elsewhere takes the last slot, once', () {
    final elsewhere = ScanCandidate(dog: _dog('elsewhere'), score: 0.9);
    final pins = {for (var i = 0; i < 8; i++) 'd$i': 50.0 * (i + 1)};
    final ids = _rank(
        pins: pins, candidates: [elsewhere], band: ScanBand.high);
    expect(ids, hasLength(kMaxPickOptions));
    expect(ids.last, 'elsewhere');
    expect(_rank(pins: pins, candidates: [elsewhere], band: ScanBand.mid),
        isNot(contains('elsewhere')));
  });

  test('a sure dog already offered by location is not moved or repeated', () {
    final near = ScanCandidate(dog: _dog('b'), score: 0.95);
    expect(
      _rank(pins: {'a': 20, 'b': 600}, candidates: [near], band: ScanBand.high),
      ['a', 'b'],
    );
  });

  test('an old wide pin counts from its edge, not its centre', () {
    final wide = _pin('wide', 0, precision: kLegacyPetPinPrecision);
    expect(
      _rank(
        pins: const {},
        dogs: [_dog('wide'), _dog('near')],
        pinList: [_pin('near', 150), wide],
      ),
      ['wide', 'near'],
    );
  });

  test('a vague fix takes its error off every distance', () {
    expect(_rank(pins: {'a': 2300}, accuracy: 500), ['a']);
  });

  test('no place: the candidates, in an order that is not their ranking', () {
    expect(
      _rank(
        pins: const {},
        here: null,
        dogs: const [],
        candidates: [
          ScanCandidate(dog: _dog('z'), score: 0.9),
          ScanCandidate(dog: _dog('a'), score: 0.7),
        ],
        band: ScanBand.high,
      ),
      ['a', 'z'],
    );
  });
}
