import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../core/location/place_trust.dart' show placeMetres;
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/pin_cache.dart';
import '../../map/data/place_namer.dart' show sameName;
import '../../map/data/place_search.dart';
import 'my_dogs_providers.dart';

/// The one-time fix-up of where older dogs live (round 3).
///
/// Before round 3 a dog's place was wherever the phone was when it was
/// registered or put on the map, which is often not where the dog lives.
/// Those dogs have no `homeSource`. Once per app run, for the signed-in
/// owner's own dogs only, this looks up each one's area text with the phone's
/// map service and moves its ~5 km area (and its map pin, if it has one) there,
/// if the answer leaves no doubt ([_sure]). Any other dog is listed instead, so
/// My Dogs can ask "Check where X lives".
///
/// Only the owner's phone writes, and only the owner's dogs (the rules allow
/// nothing else). The point found stays on the phone: only cells are stored.
class HomeFixup extends Notifier<Set<String>> {
  /// Whose dogs were looked at, so it runs once per person per app run.
  String? _doneFor;

  @override
  Set<String> build() {
    ref.listen(myDogsProvider, (_, next) {
      final uid = ref.read(currentUserProvider)?.uid;
      final dogs = next.value;
      if (uid == null || dogs == null || _doneFor == uid) return;
      _doneFor = uid;
      _run(dogs);
    }, fireImmediately: true);
    return const {};
  }

  /// Dogs still to be checked by hand: listed and not yet given a place.
  static List<Dog> toCheck(List<Dog> dogs, Set<String> ids) => [
        for (final d in dogs)
          if (ids.contains(d.id) && d.homeSource == null) d,
      ];

  Future<void> _run(List<Dog> dogs) async {
    if (!dogs.any((d) => d.homeSource == null && d.status == 'active')) return;
    // [build] starts this, and has no state to add to until it is done: with
    // nothing to look up, the list below would be there first.
    await null;
    if (!ref.mounted) return;
    final PlaceSearch search;
    try {
      search = ref.read(placeSearchProvider);
    } catch (_) {
      // No search on this device (or in a test): change nothing, and don't
      // ask the owner about dogs we never tried to look up. Next app run
      // tries again.
      return;
    }
    final repo = ref.read(dogRepositoryProvider);
    final map = ref.read(pinCacheProvider);
    final unsure = <String>{};
    // One at a time: a handful of dogs, and the phone's map service is rate
    // limited on both platforms.
    for (final dog in dogs) {
      if (dog.homeSource != null || dog.status != 'active') continue;
      final area = dog.areaLabel?.trim() ?? '';
      if (area.isEmpty) {
        unsure.add(dog.id);
        continue;
      }
      try {
        final city = dog.city?.trim() ?? '';
        FoundPlace? hit;
        if (city.isNotEmpty) {
          final FoundPlaces found;
          try {
            found = await search.find('$area, $city', most: 3);
          } catch (_) {
            // No signal, or too many questions for Apple in one minute. The
            // next app run asks again; the owner need not.
            break;
          }
          hit = _sure(found, area, city);
        }
        if (hit == null) {
          unsure.add(dog.id);
          continue;
        }
        final precision = dog.kind?.pinPrecision ?? DogKind.street.pinPrecision;
        await repo.fixHome(
          dog.id,
          HomePlace(
            cell:
                encodeGeohash(hit.at.lat, hit.at.lon, precision: precision),
            source: HomeSource.area,
          ),
        );
        map.changed(dog.id);
      } catch (_) {
        // Offline, or refused: leave the dog as it is and ask the owner.
        unsure.add(dog.id);
      }
    }
    if (unsure.isNotEmpty && ref.mounted) state = {...state, ...unsure};
  }

  /// The place that is meant without a doubt: called exactly as the dog's area,
  /// in the dog's town, and the only such one. Nobody looks at this answer, so
  /// a near miss must not move a dog to another city.
  static FoundPlace? _sure(FoundPlaces found, String area, String city) {
    final same = [
      for (final p in found.places)
        if (sameName(p.name, area) && p.isIn(city)) p,
    ];
    if (same.isEmpty) return null;
    final first = same.first;
    return same.every((p) => placeMetres(p.at, first.at) < 3000) ? first : null;
  }

  /// "It's right": the owner keeps the place the dog has.
  Future<void> confirm(String dogId) async {
    await ref.read(dogRepositoryProvider).fixHome(dogId, null);
    state = {...state}..remove(dogId);
  }
}

/// Kept for the whole app run, so the fix-up happens once.
final homeFixupProvider =
    NotifierProvider<HomeFixup, Set<String>>(HomeFixup.new);
