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
