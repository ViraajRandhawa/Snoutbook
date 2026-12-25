import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../map/application/dog_walk.dart' show WalkPoint;
import '../../map/application/my_position.dart';
import '../../scan/application/pick_ranking.dart' show metresToGeohash;
import '../../scan/application/pick_round.dart' show cellsAround;

/// The pins around [here]: those of its ~4.9 km cell and the eight around it,
/// nearest first, one per dog. The query says only the cells; the distances
/// are worked out on the phone. Null when a cell couldn't be read.
Future<List<MapPin>?> pinsAround(
  MapPinRepository pins,
  WalkPoint here, {
  DateTime? now,
}) async {
  final cell = encodeGeohash(here.lat, here.lon, precision: 5);
  final at = now ?? DateTime.now();
  try {
    final lists = await Future.wait([
      for (final c in cellsAround(cell)) pins.allPinsIn(c),
    ]);
    final seen = <String>{};
    final out = [
      for (final list in lists)
        for (final p in list)
          if (p.isShownAt(at)) p,
    ]..sort((a, b) =>
        metresToGeohash(a.cell, here).compareTo(metresToGeohash(b.cell, here)));
    return [
      for (final p in out)
        if (seen.add(p.dogId)) p,
    ];
  } on Object {
    return null;
  }
}

/// The dogs pinned around the phone, nearest first, for the dog board's
/// "Near you". Null: no position. Throws when the pins couldn't be read, so
/// the board says so instead of asking for location.
final areaDogIdsProvider = FutureProvider.autoDispose<List<String>?>((ref) async {
  // Everything ref gives is taken before the first await.
  final repository = ref.read(mapPinRepositoryProvider);
  final here = await ref.watch(myPositionProvider.future);
  if (here == null) return null;
  final pins = await pinsAround(repository, here);
  if (pins == null) throw StateError('pins around the phone not read');
  return [for (final p in pins) p.dogId];
});
