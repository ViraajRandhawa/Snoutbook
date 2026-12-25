import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/map/data/area_geocoder.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/my_dogs/application/home_fixup.dart';
import 'package:pawid/features/my_dogs/application/my_dogs_providers.dart';

const _indiranagar = (lat: 12.9719, lon: 77.6412);

class _Geocoder implements AreaGeocoder {
  final asked = <String>[];

  @override
  Future<({double lat, double lon})?> find(String area) async {
    asked.add(area);
    return area.toLowerCase().startsWith('indiranagar') ? _indiranagar : null;
  }
}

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
    final geocoder = _Geocoder();
    final repo = _Repo();
    final dogs = [
      _dog('a', area: 'Indiranagar', city: 'Bengaluru', kind: DogKind.street),
      _dog('b', area: 'Indiranagar', kind: DogKind.pet),
      _dog('c', area: 'Nowhere'),
      _dog('d'),
      _dog('e', area: 'Indiranagar', homeSource: HomeSource.pin),
    ];
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Me')),
      myDogsProvider.overrideWithValue(AsyncData(dogs)),
      areaGeocoderProvider.overrideWithValue(geocoder),
      dogRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);

    container.read(homeFixupProvider);
    await pumpEventQueue();

    expect(geocoder.asked, ['Indiranagar, Bengaluru', 'Indiranagar', 'Nowhere'],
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

  test('nothing happens while signed out', () async {
    final geocoder = _Geocoder();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWithValue(null),
      myDogsProvider.overrideWithValue(const AsyncData(<Dog>[])),
      areaGeocoderProvider.overrideWithValue(geocoder),
      dogRepositoryProvider.overrideWithValue(_Repo()),
    ]);
    addTearDown(container.dispose);
    container.read(homeFixupProvider);
    await pumpEventQueue();
    expect(geocoder.asked, isEmpty);
  });
}
