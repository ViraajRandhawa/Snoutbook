import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/scan/application/pick_ranking.dart';
import 'package:pawid/features/scan/application/pick_round.dart';

const _lat = 12.9716;
const _lon = 77.5946;
const _place = ScanPlace(lat: _lat, lon: _lon, fromPhone: true);

Dog _dog(String id, {String owner = 'alice', String status = 'active'}) => Dog(
      id: id,
      name: id,
      status: status,
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: owner,
    );

MapPin _pin(String id, {double north = 0, DateTime? expireAt}) => MapPin(
      dogId: id,
      cell: encodeGeohash(_lat + north / 111195, _lon, precision: kPinPrecision),
      kind: DogKind.street,
      name: id,
      seenAt: DateTime.now(),
      expireAt: expireAt,
    );

/// All pins are in the scan's own cell; [broken] reads fail, all or only the
/// first.
class _Pins implements MapPinRepository {
  _Pins(this.pins, {this.broken = 0});

  final List<MapPin> pins;
  int broken;
  final asked = <String>[];

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
    asked.add(prefix);
    if (broken > 0) {
      broken--;
      throw StateError('offline');
    }
    return [
      for (final p in pins)
        if (p.cell.startsWith(prefix)) p,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Dogs implements DogRepository {
  _Dogs([List<Dog> dogs = const []]) : byId = {for (final d in dogs) d.id: d};

  final Map<String, Dog> byId;
  final asked = <String>[];
  bool fail = false;

  @override
  Future<Dog?> getDog(String dogId) async {
    asked.add(dogId);
    if (fail) throw StateError('offline');
    return byId[dogId];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

PickOffer _offer({
  List<String> area = const [],
  bool areaKnown = true,
  bool areaTruncated = false,
  List<String> rows = const [],
  List<Dog> candidates = const [],
  ScanBand? band,
}) =>
    PickOffer(
      area: {for (final id in area) id: (score: null, breedAgreement: null)},
      areaKnown: areaKnown,
      areaTruncated: areaTruncated,
      rows: {
        for (final (n, id) in rows.indexed)
          id: (score: 0.9 - n / 10, rank: n, breedAgreement: null),
      },
      candidates: [
        for (final d in candidates)
          ScanCandidate(dog: d, score: 0.9, rank: rows.indexOf(d.id)),
      ],
      band: band,
      modelId: 'm1',
    );

void main() {
  Future<PickRound> build(
    PickOffer offer, {
    _Pins? pins,
    _Dogs? dogs,
    List<Dog> known = const [],
    ScanPlace? place = _place,
  }) async {
    final container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(FakeAuthRepository(
          initialUser: const AppUser(uid: 'me', displayName: 'Me'))),
      mapPinRepositoryProvider.overrideWithValue(pins ?? _Pins(const [])),
      dogRepositoryProvider.overrideWithValue(dogs ?? _Dogs()),
      metDogsProvider.overrideWithValue((_) async => const {}),
    ]);
    addTearDown(container.dispose);
    container.listen(authControllerProvider, (_, _) {});
    await container.read(authControllerProvider.future);
    return container.read(pickRoundProvider)(offer, place, known);
  }

  List<String> ids(PickRound r) => [for (final d in r.options) d.id];

  test('the area was read: the dogs with a pin here', () async {
    final pins = _Pins([_pin('a')]);
    final round = await build(_offer(area: ['a', 'far']),
        pins: pins, known: [_dog('a'), _dog('far')]);
    expect(ids(round), ['a']);
    expect(round.complete, isTrue);
    expect(pins.asked.map((c) => c.length).toSet(), {_place.geohash.length},
        reason: 'the rough cell, nothing finer');
  });

  test('one failed pin read is not "no dogs": the candidates are offered',
      () async {
    final round = await build(
      _offer(area: ['a'], rows: ['seen']),
      pins: _Pins(const [], broken: 1),
      known: [_dog('a'), _dog('seen')],
    );
    expect(ids(round), ['seen']);
    expect(round.complete, isFalse);
  });

  test('failed reads and no candidates: no options, and not complete',
      () async {
    final round = await build(_offer(area: ['a']),
        pins: _Pins(const [], broken: 9), known: [_dog('a')]);
    expect(round.options, isEmpty);
    expect(round.complete, isFalse);
  });

  test('a service that named no area is not an empty area', () async {
    final round = await build(
        _offer(areaKnown: false, rows: ['seen']),
        known: [_dog('seen')]);
    expect(ids(round), ['seen']);
    expect(round.complete, isFalse);
  });

  test('an empty area is really empty', () async {
    final round = await build(_offer());
    expect(round.options, isEmpty);
    expect(round.complete, isTrue);
    expect(round.nobodyHere, isTrue);
  });

  test('an area dog whose pin ran out is not offered, nor "no dogs here"',
      () async {
    final round = await build(
      _offer(area: ['a']),
      pins: _Pins([
        _pin('a', expireAt: DateTime.now().subtract(const Duration(days: 1))),
      ]),
      known: [_dog('a')],
    );
    expect(round.options, isEmpty);
    expect(round.complete, isTrue);
    expect(round.nobodyHere, isFalse);
  });

  test('a weak candidate from elsewhere is not offered, nor "no dogs here"',
      () async {
    final round = await build(
      _offer(rows: ['seen'], candidates: [_dog('seen')], band: ScanBand.mid),
      known: [_dog('seen')],
    );
    expect(round.options, isEmpty);
    expect(round.complete, isTrue);
    expect(round.nobodyHere, isFalse);
  });

  test('a cut area list is not complete', () async {
    final round = await build(_offer(areaTruncated: true));
    expect(round.complete, isFalse);
    expect(round.someUnread, isFalse);
  });

  test('no place: the candidates, and not complete', () async {
    final round = await build(_offer(area: ['a'], rows: ['seen']),
        known: [_dog('a'), _dog('seen')], place: null);
    expect(ids(round), ['seen']);
    expect(round.complete, isFalse);
  });

  test('a dog that could not be read makes the round incomplete', () async {
    final round = await build(_offer(area: ['a']),
        pins: _Pins([_pin('a')]), dogs: _Dogs()..fail = true);
    expect(round.options, isEmpty);
    expect(round.complete, isFalse);
    expect(round.someUnread, isTrue);
  });

  test('a dog that is gone does not', () async {
    final round = await build(_offer(area: ['a']), pins: _Pins([_pin('a')]));
    expect(round.options, isEmpty);
    expect(round.complete, isTrue);
  });

  test('which dogs are read by id says nothing about the exact place',
      () async {
    final area = [for (var i = 0; i < 60; i++) 'd$i'];
    Future<_Dogs> lookups(double north) async {
      final dogs = _Dogs([for (final id in area) _dog(id)]);
      await build(
        _offer(area: area),
        dogs: dogs,
        pins: _Pins([
          for (final (n, id) in area.indexed) _pin(id, north: 10.0 * n),
        ]),
        place: ScanPlace(lat: _lat + north / 111195, lon: _lon, fromPhone: true),
      );
      return dogs;
    }

    final here = await lookups(0);
    final there = await lookups(500);
    expect(here.asked, hasLength(kMaxPickLookups));
    expect(there.asked, here.asked);
  });

  test('the service\'s own rows are read first', () async {
    final area = [for (var i = 0; i < 60; i++) 'd$i'];
    final dogs = _Dogs([_dog('row')]);
    final round = await build(
      _offer(area: area, rows: ['row'], band: ScanBand.high),
      dogs: dogs,
      pins: _Pins([for (final id in area) _pin(id)]),
    );
    expect(dogs.asked.first, 'row');
    expect(ids(round), contains('row'));
    expect(round.complete, isFalse, reason: 'more dogs than it may read');
  });

  test('the second row never takes the first one\'s place', () async {
    final round = await build(
      _offer(
          rows: ['gone', 'second'],
          candidates: [_dog('second')],
          band: ScanBand.high),
      known: [_dog('second')],
    );
    expect(round.options, isEmpty);
  });

  test('a dog whose person is gone is not offered', () async {
    final orphan = _dog('a', owner: '');
    final near = await build(_offer(area: ['a'], rows: ['a']),
        pins: _Pins([_pin('a')]), known: [orphan]);
    expect(near.options, isEmpty);
    final nowhere =
        await build(_offer(rows: ['a']), known: [orphan], place: null);
    expect(nowhere.options, isEmpty);
  });

  test('cells around: the cell itself and its neighbours', () {
    final cells = cellsAround(_place.geohash);
    expect(cells, contains(_place.geohash));
    expect(cells, hasLength(9));
    expect(isPickable(_dog('a')), isTrue);
  });
}
