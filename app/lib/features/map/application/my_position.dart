import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/map_location.dart';
import 'dog_walk.dart' show WalkPoint;

/// Roughly where the phone is, if Snoutbook may already know (it never asks
/// here: screens that need it ask with their own words). Null when it may
/// not, or no fix came. Stays on the phone; queries carry only geohash cells.
final myPositionProvider = FutureProvider.autoDispose<WalkPoint?>((ref) async {
  final location = ref.read(mapLocationProvider);
  if (await location.access(ask: false) != MapAccess.granted) return null;
  return location.roughPosition();
});

/// Why [myPositionProvider] has no answer: [MapAccess.granted] means the phone
/// may be found and wasn't (indoors, no signal), so asking for location again
/// helps nobody. Looked up again after every try, not while one runs: "not
/// found" would be said before the phone had looked.
final myLocationAccessProvider =
    FutureProvider.autoDispose<MapAccess>((ref) async {
  final location = ref.read(mapLocationProvider);
  try {
    await ref.watch(myPositionProvider.future);
  } on Object {
    // No position either way.
  }
  return location.access(ask: false);
});
