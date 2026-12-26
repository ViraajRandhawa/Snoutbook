import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/scan/application/area_round.dart';
import 'package:pawid/features/scan/application/pick_round.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';

/// What a scan answers when the dogs around it can't be read. With no signal
/// it said "No dogs we can show here" and offered to register the dog, who may
/// well live there (found by the simulator test, #336).

const _lat = 12.9716;
const _lon = 77.5946;
const _place = ScanPlace(lat: _lat, lon: _lon, fromPhone: true);

Dog _dog(String id, {String owner = 'alice', String? area}) => Dog(
      id: id,
      name: id,
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: owner,
      approxGeohash: area,
    );

MapPin _pin(String id) => MapPin(
      dogId: id,
      cell: encodeGeohash(_lat, _lon, precision: kPinPrecision),
      kind: DogKind.street,
      name: id,
      seenAt: DateTime.now(),
    );

/// The first [broken] reads fail.
class _Pins implements MapPinRepository {
  _Pins(this.pins, {this.broken = 0});

  final List<MapPin> pins;
  int broken;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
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
  _Dogs(this.byId, {this.fail = false});

  final Map<String, Dog> byId;
  final bool fail;

  @override
  Future<Dog?> getDog(String dogId) async =>
      fail ? throw StateError('offline') : byId[dogId];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  Future<PickRound> round({
    List<MapPin> pins = const [],
    int broken = 0,
    List<Dog> dogs = const [],
    bool dogsFail = false,
    List<Dog> known = const [],
  }) {
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      mapPinRepositoryProvider.overrideWithValue(_Pins(pins, broken: broken)),
      dogRepositoryProvider.overrideWithValue(
          _Dogs({for (final d in dogs) d.id: d}, fail: dogsFail)),
      metDogsProvider.overrideWithValue((_) async => const {}),
    ]);
    addTearDown(container.dispose);
    return container.read(areaRoundProvider)(_place, known, Future.value(null));
  }

  // By what the screen says, "Try again" with the same photo under it.
  final saysNotLoaded = throwsA(predicate<Object>(
    (e) => failureSubtitle(e) ==
        'We couldn’t load the dogs around here. '
            'Check your connection and try again.',
    'an error the scan screen explains',
  ));

  test('no signal is said, not answered with "no dogs"', () async {
    await expectLater(round(broken: 9), saysNotLoaded);
  });

  test('no signal is said to someone with a dog of their own here too', () async {
    final mine = _dog('mine', owner: 'me', area: _place.geohash);
    expect([for (final d in (await round(known: [mine])).options) d.id], ['mine'],
        reason: 'with signal the dog is offered');
    await expectLater(round(broken: 9, known: [mine]), saysNotLoaded);
  });

  // "Some dogs may be registered around here that we can't show" is true then,
  // and that page has a way on: one read that fails every time must not keep
  // anybody from registering a dog.
  for (final (what, broken, dogsFail) in [
    ('one of the nine cells', 1, false),
    ('eight of the nine cells', 8, false),
    ('the one dog with a pin here', 0, true),
  ]) {
    test('$what could not be read: a round, but not "no dogs on file"', () async {
      final r = await round(
          broken: broken,
          pins: [if (dogsFail) _pin('a')],
          dogsFail: dogsFail);
      expect(r.options, isEmpty);
      expect(r.complete, isFalse);
      expect(r.nobodyHere, isFalse);
    });
  }

  test('a part that could not be read does not hide the dogs that could',
      () async {
    // The phone's own list has 'mine'; one of the nine cells fails.
    final mine = _dog('mine', owner: 'me', area: _place.geohash);
    final r = await round(broken: 1, known: [mine]);
    expect([for (final d in r.options) d.id], ['mine']);
    expect(r.complete, isFalse);
    expect(r.someUnread, isTrue);
  });

  test('one of two dogs could not be read: the other is offered, and it is '
      'known that one is missing', () async {
    final r = await round(
        pins: [_pin('a'), _pin('b')], known: [_dog('a')], dogsFail: true);
    expect([for (final d in r.options) d.id], ['a']);
    expect(r.someUnread, isTrue);
  });

  test('more dogs than a scan looks up is nothing that trying again helps',
      () async {
    final ids = [for (var i = 0; i <= kMaxPickLookups; i++) 'd$i'];
    final r = await round(
        pins: [for (final id in ids) _pin(id)],
        dogs: [for (final id in ids) _dog(id)]);
    expect(r.options, isNotEmpty);
    expect(r.complete, isFalse);
    expect(r.someUnread, isFalse);
  });

  test('everything read and nobody there: no dogs on file', () async {
    final r = await round();
    expect(r.options, isEmpty);
    expect(r.nobodyHere, isTrue);
  });

  test('everything read, and the one dog is gone since: no error', () async {
    final r = await round(pins: [_pin('gone')]);
    expect(r.options, isEmpty);
    expect(r.complete, isTrue);
    expect(r.nobodyHere, isFalse);
  });
}
