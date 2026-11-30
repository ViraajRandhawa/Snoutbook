import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../core/location/scan_place.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../../data/scan/scan_result.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/application/dog_walk.dart' show metresBetween;
import 'pick_ranking.dart';

/// Works out the dogs to offer for a scan. [known] is the phone's list of dogs.
typedef PickRoundBuilder = Future<PickRound> Function(
  PickOffer offer,
  ScanPlace? place,
  List<Dog> known,
);

/// Dogs near the place that the phone's list doesn't hold are read one by one;
/// more than this many of them are farther than the ones that will be shown.
const _maxLookups = 12;

/// The round of one scan (ADR-0038). Reads the pins of the scan's ~4.9 km cell
/// and the eight around it, so the query says no more than the scan already
/// did; the distances are worked out here and go nowhere. A read that fails
/// costs only what it would have added.
final pickRoundProvider = Provider<PickRoundBuilder>((ref) {
  return (offer, place, known) async {
    final repo = ref.read(dogRepositoryProvider);
    final uid = ref.read(currentUserProvider)?.uid;
    final now = DateTime.now();
    final dogs = {for (final d in known) d.id: d};
    final here = place != null && place.isExact ? place : null;

    var pins = const <MapPin>[];
    var metAt = const <String, DateTime>{};
    if (here != null && offer.area.isNotEmpty) {
      final repoPins = ref.read(mapPinRepositoryProvider);
      final (p, m) = await (
        Future.wait([
          for (final cell in cellsAround(here.geohash))
            _or(() => repoPins.allPinsIn(cell), const <MapPin>[]),
        ]),
        _or(() => ref.read(metDogsProvider)(uid), const <String, DateTime>{}),
      ).wait;
      pins = [for (final list in p) ...list];
      metAt = m;

      final point = (lat: here.lat, lon: here.lon);
      double away(MapPin pin) {
        final c = decodeGeohash(pin.cell);
        return metresBetween(
            point, (lat: c.centreLatitude, lon: c.centreLongitude));
      }

      final missing = [
        for (final pin in pins)
          if (offer.area.containsKey(pin.dogId) &&
              !dogs.containsKey(pin.dogId) &&
              pin.isShownAt(now))
            pin,
      ]..sort((a, b) => away(a).compareTo(away(b)));
      final fetched = await Future.wait([
        for (final pin in missing.take(_maxLookups))
          _or(() => repo.getDog(pin.dogId), null),
      ]);
      for (final dog in fetched) {
        if (dog != null) dogs[dog.id] = dog;
      }
    }

    final topId = offer.topDogId;
    final top = topId == null
        ? null
        : dogs[topId] ??
            offer.candidates
                .where((c) => c.dog.id == topId)
                .map((c) => c.dog)
                .firstOrNull ??
            await _or(() => repo.getDog(topId), null);

    return PickRound(
      offer: offer,
      place: place,
      topName: top?.name,
      options: rankPickOptions(PickInputs(
        dogs: dogs,
        areaScores: offer.area,
        candidates: offer.candidates,
        band: offer.band,
        uid: uid,
        now: now,
        here: here == null ? null : (lat: here.lat, lon: here.lon),
        accuracyMetres: here?.accuracyMetres ?? 0,
        pins: pins,
        metAt: metAt,
      )),
    );
  };
});

/// The cell and the eight around it (fewer at the poles and the date line).
Set<String> cellsAround(String cell) {
  final c = decodeGeohash(cell);
  final h = (c.north - c.south) / 2;
  final w = (c.east - c.west) / 2;
  return geohashesCovering(
        south: c.south - h,
        west: c.west - w,
        north: c.north + h,
        east: c.east + w,
        precision: cell.length,
      ) ??
      {cell};
}

Future<T> _or<T>(Future<T> Function() read, T otherwise) async {
  try {
    return await read();
  } on Object {
    return otherwise;
  }
}

/// When the person last met each dog (their own `meets`, ADR-0031).
final metDogsProvider =
    Provider<Future<Map<String, DateTime>> Function(String? uid)>((ref) {
  final db = ref.watch(firestoreProvider);
  return (uid) async {
    if (uid == null) return const {};
    final snap = await db
        .collection('meets')
        .where('uid', isEqualTo: uid)
        .limit(300)
        .get();
    return {
      for (final doc in snap.docs)
        if (doc.data() case {'dogId': final String id, 'at': final Timestamp at})
          id: at.toDate(),
    };
  };
});
