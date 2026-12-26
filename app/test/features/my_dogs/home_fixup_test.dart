import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/map/data/place_search.dart';
import 'package:pawid/features/my_dogs/application/home_fixup.dart';
import 'package:pawid/features/my_dogs/application/my_dogs_providers.dart';

import '../../fakes/place_search.dart';

const _indiranagar = (lat: 12.9719, lon: 77.6412);

class _Repo implements DogRepository {
  final fixed = <String, HomePlace?>{};

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {
    fixed[dogId] = place;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Dog _dog(String id,
        {String? area, String? city, String? homeSource, DogKind? kind}) =>
    Dog(
      id: id,
      name: 'Dog $id',
      status: 'active',
      sex: 'unknown',
      ageBand: 'unknown',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'me',
      areaLabel: area,
      city: city,
      homeSource: homeSource,
      kind: kind,
      approxGeohash: 'tdr1v',
    );

void main() {
  test('older dogs are placed from their area once; the rest are listed',
      () async {
    final search = FakePlaceSearch();
    final repo = _Repo();
    final dogs = [
      _dog('a', area: 'Indiranagar', city: 'Bengaluru', kind: DogKind.street),
      _dog('b', area: 'Indiranagar', city: 'Bengaluru', kind: DogKind.pet),
      _dog('c', area: 'Nowhere', city: 'Bengaluru'),
      _dog('d'),
      _dog('e', area: 'Indiranagar', homeSource: HomeSource.pin),
    ];
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      myDogsProvider.overrideWithValue(AsyncData(dogs)),
      placeSearchProvider.overrideWithValue(search),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);

    container.read(homeFixupProvider);
    await pumpEventQueue();

    expect(
        search.asked,
        [
          'Indiranagar, Bengaluru',
          'Indiranagar, Bengaluru',
          'Nowhere, Bengaluru'
        ],
        reason: 'a dog with a homeSource is never looked up again');
    expect(repo.fixed.keys, ['a', 'b']);
    expect(container.read(pinCacheProvider).changes, 2,
        reason: 'the map reads both pins again (sb49)');
    expect(repo.fixed['a']!.cell,
        encodeGeohash(_indiranagar.lat, _indiranagar.lon, precision: 8));
    expect(repo.fixed['b']!.cell.length, 8,
        reason: 'a pet at the same precision (ADR-0033)');
    expect(repo.fixed['a']!.source, HomeSource.area);
    expect(container.read(homeFixupProvider), {'c', 'd'});
    expect(HomeFixup.toCheck(dogs, container.read(homeFixupProvider))
        .map((d) => d.id), ['c', 'd']);

    await container.read(homeFixupProvider.notifier).confirm('c');
    expect(repo.fixed.containsKey('c'), isTrue);
    expect(repo.fixed['c'], isNull, reason: '"It’s right" keeps the place');
    expect(container.read(homeFixupProvider), {'d'});
  });

  test('a hit that leaves any doubt moves no dog: the owner is asked',
      () async {
    FoundPlace place(String name, String city, double lat) => FoundPlace(
          name: name,
          address: '$city, India',
          at: (lat: lat, lon: 77.2),
          city: city,
        );
    final cases = <String, List<FoundPlace>>{
      // Another town: Apple's first answer to "Greater Kailash".
      'Greater Kailash': [place('Greater Kailash', 'Jammu', 32.7)],
      // Only something like it.
      'Mandi House': [place('Mandi House Cafe', 'New Delhi', 28.6)],
      // Two of that name in the town.
      'Sector 18': [
        place('Sector 18', 'New Delhi', 28.6),
        place('Sector 18', 'New Delhi', 28.7),
      ],
    };
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      myDogsProvider.overrideWithValue(AsyncData([
        for (final area in cases.keys)
          _dog(area, area: area, city: 'New Delhi', kind: DogKind.street),
        // No town: Indiranagar is in many.
        _dog('no town', area: 'Indiranagar', kind: DogKind.street),
      ])),
      placeSearchProvider.overrideWithValue(FakePlaceSearch(
          [kIndiranagar, for (final hits in cases.values) ...hits])),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);
    container.read(homeFixupProvider);
    await pumpEventQueue();
    expect(repo.fixed, isEmpty);
    expect(container.read(homeFixupProvider), {...cases.keys, 'no town'});
  });

  test('no signal: nothing moves, nobody is asked, the next start tries again',
      () async {
    final search = FakePlaceSearch()..fail = Exception('no signal');
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      myDogsProvider.overrideWithValue(AsyncData([
        for (final id in ['a', 'b'])
          _dog(id, area: 'Indiranagar', city: 'Bengaluru'),
      ])),
      placeSearchProvider.overrideWithValue(search),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);
    container.read(homeFixupProvider);
    await pumpEventQueue();
    expect(search.asked, hasLength(1), reason: 'the others would fail too');
    expect(repo.fixed, isEmpty);
    expect(container.read(homeFixupProvider), isEmpty);
  });

  test('only dogs without an area: all are listed, and nothing breaks',
      () async {
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      myDogsProvider.overrideWithValue(AsyncData([_dog('a'), _dog('b')])),
      placeSearchProvider.overrideWithValue(FakePlaceSearch()),
      dogRepositoryProvider.overrideWithValue(_Repo()),
    ]);
    addTearDown(container.dispose);
    expect(container.read(homeFixupProvider), isEmpty);
    await pumpEventQueue();
    expect(container.read(homeFixupProvider), {'a', 'b'});
  });

  test('nothing happens while signed out', () async {
    final search = FakePlaceSearch();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWithValue(null),
      myDogsProvider.overrideWithValue(const AsyncData(<Dog>[])),
      placeSearchProvider.overrideWithValue(search),
      dogRepositoryProvider.overrideWithValue(_Repo()),
    ]);
    addTearDown(container.dispose);
    container.read(homeFixupProvider);
    await pumpEventQueue();
    expect(search.asked, isEmpty);
  });
}
