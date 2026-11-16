import '../../../core/location/geohash.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';

/// The part of the map on screen.
typedef MapBox = ({double south, double west, double north, double east});

/// The map's pins, loaded by geohash prefix and kept for the session
/// (ADR-0025 § reads). Dev Firestore has no billing (50k reads a day), so:
///
/// * a view is covered by at most [maxCells] prefixes, at the finest
///   precision (5 down to 1) that manages it, so zoomed out to a state or the
///   whole country there are still dogs, from a handful of queries;
/// * each prefix is one query of at most [MapPinRepository.queryLimit] pins;
/// * a prefix that came back with fewer than the limit holds every pin under
///   it, so the finer prefixes inside it are not asked for again while it is
///   [fresh]; one that hit the limit is a sample, and zooming in asks for the
///   finer prefixes.
///
/// Worst case per stop of the map: [maxCells] × 200 reads; panning around an
/// area already seen costs nothing.
class PinCache {
  PinCache({
    this.fresh = const Duration(minutes: 10),
    this.maxCells = 6,
    this.limit = MapPinRepository.queryLimit,
  });

  final Duration fresh;
  final int maxCells;
  final int limit;

  final _pins = <String, MapPin>{};
  final _loadedAt = <String, DateTime>{};
  final _complete = <String>{};

  /// Every pin loaded so far.
  Iterable<MapPin> get pins => _pins.values;

  /// The prefixes that cover [box]: the finest precision at which at most
  /// [maxCells] do, or null if even single-character cells can't (most of the
  /// world on screen).
  Set<String>? cellsFor(MapBox box) {
    for (var p = kGeohashPrecision; p >= 1; p--) {
      final cells = geohashesCovering(
        south: box.south,
        west: box.west,
        north: box.north,
        east: box.east,
        precision: p,
        max: maxCells,
      );
      if (cells != null) return cells;
    }
    return null;
  }

  bool _fresh(String prefix, DateTime now) {
    final at = _loadedAt[prefix];
    return at != null && now.difference(at) < fresh;
  }

  /// Of [cells], those that still need a query at [now].
  List<String> toLoad(Iterable<String> cells, DateTime now) => [
        for (final c in cells)
          if (!_covered(c, now)) c,
      ];

  bool _covered(String cell, DateTime now) {
    if (_fresh(cell, now)) return true;
    for (var n = 1; n < cell.length; n++) {
      final p = cell.substring(0, n);
      if (_complete.contains(p) && _fresh(p, now)) return true;
    }
    return false;
  }

  /// Takes the answer to the query for [prefix].
  void put(String prefix, List<MapPin> pins, DateTime now) {
    final complete = pins.length < limit;
    if (complete) {
      // The whole prefix is known: pins under it that are gone, went.
      _pins.removeWhere((_, p) => p.cell.startsWith(prefix));
      _complete.add(prefix);
    } else {
      _complete.remove(prefix);
    }
    for (final p in pins) {
      _pins[p.dogId] = p;
    }
    _loadedAt[prefix] = now;
  }

  /// Forget when things were loaded (pull to retry); the pins stay drawn.
  void expire() {
    _loadedAt.clear();
    _complete.clear();
  }
}
