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
import 'pick_ranking.dart';
import '../../../core/env/backend.dart';
import '../../../data/supabase/client.dart';

/// Works out the dogs to offer for a scan. [known] is the phone's list of dogs.
typedef PickRoundBuilder = Future<PickRound> Function(
  PickOffer offer,
  ScanPlace? place,
  List<Dog> known,
);

/// Dogs of the area that the phone's list doesn't hold are read one by one, at
/// most this many. Which ones says nothing about the exact place: see
/// [pickOrder].
const kMaxPickLookups = 40;

/// How long a read for the round may take before it counts as failed.
const _readTimeout = Duration(seconds: 8);

/// The round of one scan (ADR-0038). Reads the pins of the scan's ~4.9 km cell
/// and the eight around it, so the query says no more than the scan already
/// did; the distances are worked out here and go nowhere.
///
/// When the dogs here could not all be read, the scan's own candidates are
/// offered as if there were no place, and the round is not [PickRound.complete]:
/// a failed read must never look like "no dogs here", and neither may dogs the
/// service named that can't be offered: [PickRound.nobodyHere].
final pickRoundProvider = Provider<PickRoundBuilder>((ref) {
  return (offer, place, known) async {
    final repo = ref.read(dogRepositoryProvider);
    final uid = ref.read(currentUserProvider)?.uid;
    final now = DateTime.now();
    final dogs = {for (final d in known) d.id: d};
    final here = place != null && place.isExact ? place : null;
    final seed = offer.ticket?.scanId ?? '';

    var pins = const <MapPin>[];
    var pinsRead = here != null && offer.areaKnown;
    var someUnread = false;
    var metAt = const <String, DateTime>{};
    if (here != null && offer.area.isNotEmpty) {
      final repoPins = ref.read(mapPinRepositoryProvider);
      final (p, m) = await (
        Future.wait([
          for (final cell in cellsAround(here.geohash))
            _or<List<MapPin>?>(() => repoPins.allPinsIn(cell), null),
        ]),
        _or(() => ref.read(metDogsProvider)(uid), const <String, DateTime>{}),
      ).wait;
      pins = [for (final list in p) ...?list];
      someUnread = p.contains(null);
      pinsRead = pinsRead && !someUnread;
      metAt = m;
    }

    // The service's rows first, so its first row is really its first; then the
    // area's dogs, in an order that doesn't depend on where the phone is.
    final missing = {
      ...offer.rows.keys,
      for (final pin in pins)
        if (offer.area.containsKey(pin.dogId) && pin.isShownAt(now)) pin.dogId,
    }.where((id) => !dogs.containsKey(id)).toList()
      ..sort((a, b) {
        final row = (offer.rows.containsKey(a) ? 0 : 1) -
            (offer.rows.containsKey(b) ? 0 : 1);
        return row != 0
            ? row
            : pickOrder(seed, a).compareTo(pickOrder(seed, b));
      });
    var dogsRead = missing.length <= kMaxPickLookups;
    final fetched = await Future.wait([
      for (final id in missing.take(kMaxPickLookups))
        _or<(Dog?,)?>(() async => (await repo.getDog(id),), null),
    ]);
    for (final read in fetched) {
      if (read == null) {
        dogsRead = false;
        someUnread = true;
      }
      if (read?.$1 case final dog?) dogs[dog.id] = dog;
    }

    final rowIds = offer.rows.keys.toList()
      ..sort((a, b) =>
          (offer.rows[a]!.rank ?? 0).compareTo(offer.rows[b]!.rank ?? 0));
    final candidates = rowIds.isEmpty
        ? offer.candidates
        : [
            for (final id in rowIds)
              if (dogs[id] case final dog?)
                ScanCandidate(
                  dog: dog,
                  score: offer.rows[id]!.score,
                  rank: offer.rows[id]!.rank,
                  breedAgreement: offer.rows[id]!.breedAgreement,
                ),
          ];

    final topId = offer.topDogId;
    final top = topId == null
        ? null
        : dogs[topId] ??
            candidates
                .where((c) => c.dog.id == topId)
                .map((c) => c.dog)
                .firstOrNull ??
            await _or(() => repo.getDog(topId), null);

    List<Dog> rank({required bool byPlace}) => rankPickOptions(PickInputs(
          dogs: dogs,
          areaScores: offer.area,
          candidates: candidates,
          band: offer.band,
          uid: uid,
          now: now,
          seed: seed,
          here: byPlace && here != null ? (lat: here.lat, lon: here.lon) : null,
          accuracyMetres: here?.accuracyMetres ?? 0,
          pins: pins,
          metAt: metAt,
        ));

    final complete = pinsRead && dogsRead && !offer.areaTruncated;
    var options = rank(byPlace: pinsRead);
    if (options.isEmpty && !complete && here != null) {
      options = rank(byPlace: !pinsRead);
    }
    return PickRound(
      offer: offer,
      place: place,
      topName: top?.name,
      complete: complete,
      someUnread: someUnread,
      options: options,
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
    return await read().timeout(_readTimeout);
  } on Object {
    return otherwise;
  }
}

/// When the person last met each dog (their own `meets`, ADR-0031).
final metDogsProvider =
    Provider<Future<Map<String, DateTime>> Function(String? uid)>((ref) {
  if (kSupabase) {
    final sbdb = ref.watch(supabaseClientProvider);
    return (uid) async {
      if (uid == null) return const {};
      final rows = await sbdb
          .from('meets')
          .select('dog_id, at')
          .eq('uid', uid)
          .order('at', ascending: false)
          .limit(300);
      return {
        for (final r in rows)
          if ((r['dog_id'], dateOf(r['at'])) case (final String id, final DateTime at)) id: at,
      };
    };
  }
  final db = ref.watch(firestoreProvider);
  return (uid) async {
    if (uid == null) return const {};
    final snap = await db
        .collection('meets')
        .where('uid', isEqualTo: uid)
        .orderBy('at', descending: true)
        .limit(300)
        .get();
    return {
      for (final doc in snap.docs)
        if (doc.data() case {'dogId': final String id, 'at': final Timestamp at})
          id: at.toDate(),
    };
  };
});
