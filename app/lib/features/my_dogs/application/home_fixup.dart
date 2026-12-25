import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/area_geocoder.dart';
import '../../map/data/pin_cache.dart';
import 'my_dogs_providers.dart';

/// The one-time fix-up of where older dogs live (round 3).
///
/// Before round 3 a dog's place was wherever the phone was when it was
/// registered or put on the map, which is often not where the dog lives.
/// Those dogs have no `homeSource`. Once per app run, for the signed-in
/// owner's own dogs only, this looks up each one's area text with the phone's
/// geocoder and moves its ~5 km area (and its map pin, if it has one) there.
/// A dog with no area text, or one the geocoder can't find, is listed instead
/// so My Dogs can ask "Check where X lives".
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
    final AreaGeocoder geocoder;
    try {
      geocoder = ref.read(areaGeocoderProvider);
    } catch (_) {
      // No geocoder on this device (or in a test): change nothing, and don't
      // ask the owner about dogs we never tried to look up. Next app run
      // tries again.
      return;
    }
    final repo = ref.read(dogRepositoryProvider);
    final map = ref.read(pinCacheProvider);
    final unsure = <String>{};
    // One at a time: a handful of dogs, and the phone's geocoder is rate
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
        final hit = await geocoder.find(city.isEmpty ? area : '$area, $city');
        if (hit == null) {
          unsure.add(dog.id);
          continue;
        }
        final precision = dog.kind?.pinPrecision ?? DogKind.street.pinPrecision;
        await repo.fixHome(
          dog.id,
          HomePlace(
            cell: encodeGeohash(hit.lat, hit.lon, precision: precision),
            source: HomeSource.area,
          ),
        );
        map.changed(dog.id);
      } catch (_) {
        // Offline, or refused: leave the dog as it is and ask the owner.
        unsure.add(dog.id);
      }
    }
    if (unsure.isNotEmpty) state = {...state, ...unsure};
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
