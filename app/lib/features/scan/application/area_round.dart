import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/scan_place.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../../data/scan/scan_result.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/application/dog_walk.dart' show WalkPoint;
import 'pick_ranking.dart';
import 'pick_round.dart';

/// Round 7: the AI no longer chooses or ranks anything a person sees. Whether
/// the old matching runs at all is this switch, off; its code stays.
const kAiMatching = bool.fromEnvironment('AI_MATCHING');

/// How long a read for the area may take before it counts as failed.
const _readTimeout = Duration(seconds: 8);

/// The dogs around a scan couldn't be read, for want of signal mostly. Not an
/// answer: "no dogs here, register this one" would give a dog who lives here a
/// second page.
class AreaUnread implements Exception {
  const AreaUnread();
}

/// The dogs of one area, read the way a scan and the home list both need:
/// the pins of the place's ~4.9 km cell and the eight around it, so the query
/// says no more than the cell; the distances are worked out here and go
/// nowhere.
class AreaRead {
  const AreaRead({
    required this.dogs,
    required this.pins,
    required this.metAt,
    required this.ownUnpinned,
    required this.complete,
    required this.failed,
  });

  /// Every dog this read could show, by id.
  final Map<String, Dog> dogs;
  final List<MapPin> pins;

  /// When the person last met each dog.
  final Map<String, DateTime> metAt;

  /// The person's own dogs without a pin whose home area is in the cells:
  /// offered to them only, never to anyone else.
  final Set<String> ownUnpinned;

  /// False when a part of it couldn't be read: no dogs is then not "nobody".
  final bool complete;

  /// Whether a read failed. A crowded area, where only the nearest are read,
  /// isn't complete either, but nothing went wrong there.
  final bool failed;

  /// Every dog id a pick here may name (the receipt's `area`, built the same
  /// way by the service).
  Set<String> get ids => {
        for (final p in pins) p.dogId,
        ...ownUnpinned,
      };
}

/// [here], when given, decides which unread dogs are read first: the
/// nearest, since only [kMaxPickLookups] are.
typedef AreaReader = Future<AreaRead> Function(
  String cell,
  List<Dog> known, {
  WalkPoint? here,
});

/// Reads the area around [cell] (a geohash of any precision ≥ 5; only its
/// first five characters are used). Throws [AreaUnread] when no pin could be
/// read at all.
final areaReaderProvider = Provider<AreaReader>((ref) {
  return (cell, known, {here}) async {
    final repoPins = ref.read(mapPinRepositoryProvider);
    final repo = ref.read(dogRepositoryProvider);
    final uid = ref.read(currentUserProvider)?.uid;
    final now = DateTime.now();
    final cells = cellsAround(cell.substring(0, math.min(5, cell.length)));
    final (lists, metAt) = await (
      Future.wait([
        for (final c in cells) _or<List<MapPin>?>(() => repoPins.allPinsIn(c), null),
      ]),
      _or(() => ref.read(metDogsProvider)(uid), const <String, DateTime>{}),
    ).wait;
    if (lists.every((l) => l == null)) throw const AreaUnread();
    var failed = lists.contains(null);
    final pins = [
      for (final list in lists)
        for (final pin in list ?? const <MapPin>[])
          if (pin.isShownAt(now)) pin,
    ];
    final dogs = {for (final d in known) d.id: d};
    final pinned = {for (final p in pins) p.dogId};
    final ownUnpinned = {
      for (final d in known)
        if (uid != null &&
            d.registeredBy == uid &&
            !pinned.contains(d.id) &&
            (d.approxGeohash ?? '').length >= 5 &&
            cells.contains(d.approxGeohash!.substring(0, 5)))
          d.id,
    };
    final pinCell = {for (final p in pins) p.dogId: p.cell};
    double away(String id) => here == null
        ? 0
        : metresToGeohash(pinCell[id]!, here);
    final missing = pinned.where((id) => !dogs.containsKey(id)).toList()
      ..sort((a, b) {
        final by = away(a).compareTo(away(b));
        return by != 0 ? by : a.compareTo(b);
      });
    final fetched = await Future.wait([
      for (final id in missing.take(kMaxPickLookups))
        _or<(Dog?,)?>(() async => (await repo.getDog(id),), null),
    ]);
    for (final read in fetched) {
      if (read == null) failed = true;
      if (read?.$1 case final dog?) dogs[dog.id] = dog;
    }
    return AreaRead(
      dogs: dogs,
      pins: pins,
      metAt: metAt,
      ownUnpinned: ownUnpinned,
      complete: !failed && missing.length <= kMaxPickLookups,
      failed: failed,
    );
  };
});

/// Builds a scan's round from the area alone ([kAiMatching] off): the nearest
/// dogs first, then ones the person knows; nothing from the AI. Throws
/// [AreaUnread] when there is nobody to offer because a read failed.
typedef AreaRoundBuilder = Future<PickRound> Function(
  ScanPlace? place,
  List<Dog> known,
  Future<ConfirmationTicket?> ticketLater,
);

final areaRoundProvider = Provider<AreaRoundBuilder>((ref) {
  return (place, known, ticketLater) async {
    // Nothing from the service decides what is shown: the round is the same
    // whether the ticket comes or not.
    final here = place != null && place.isExact ? place : null;
    if (here == null) {
      return PickRound(
        offer: const PickOffer(area: {}, candidates: [], modelId: '', areaKnown: false),
        options: const [],
        place: place,
        complete: false,
        ticketLater: ticketLater,
      );
    }
    final area = await ref.read(areaReaderProvider)(
      here.geohash,
      known,
      here: (lat: here.lat, lon: here.lon),
    );
    final ids = area.ids;
    final offer = PickOffer(
      area: {for (final id in ids) id: (score: null, breedAgreement: null)},
      candidates: const [],
      modelId: '',
    );
    final options = rankPickOptions(PickInputs(
      dogs: area.dogs,
      areaScores: offer.area,
      candidates: const [],
      band: null,
      uid: ref.read(currentUserProvider)?.uid,
      now: DateTime.now(),
      here: (lat: here.lat, lon: here.lon),
      accuracyMetres: here.accuracyMetres,
      pins: area.pins,
      metAt: area.metAt,
      areaMode: true,
    ));
    if (options.isEmpty && area.failed) throw const AreaUnread();
    final shown = {for (final d in options) d.id};
    return PickRound(
      offer: offer,
      options: options,
      place: place,
      complete: area.complete,
      ticketLater: ticketLater,
      metres: {
        for (final pin in area.pins)
          if (shown.contains(pin.dogId))
            pin.dogId: metresToGeohash(pin.cell, (lat: here.lat, lon: here.lon)),
      },
    );
  };
});

Future<T> _or<T>(Future<T> Function() read, T otherwise) async {
  try {
    return await read().timeout(_readTimeout);
  } on Object {
    return otherwise;
  }
}
