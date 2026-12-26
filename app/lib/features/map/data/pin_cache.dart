import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/geohash.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/map/map_pin_repository.dart';

/// The part of the map on screen.
typedef MapBox = ({double south, double west, double north, double east});

/// The map's pins, loaded by geohash prefix and kept for the session
/// (ADR-0026 § 2). Dev Firestore has no billing (50k reads a day), so:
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
///
/// A dog removed on this phone, or found archived or gone when its sheet
/// opens, is [forget]-ed: its pin leaves the map at once, and a stale answer
/// that still holds it can't bring it back. The rules already keep an
/// archived dog's pin out of Firestore (ADR-0027); this is the copy the phone
/// had loaded before.
class PinCache extends ChangeNotifier {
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

  /// Dogs taken off the map on this phone, and when.
  final _forgotten = <String, DateTime>{};

  /// Per dog, the [mark] of its last change on this phone.
  final _changedAt = <String, int>{};

  /// Counts the changes made on this phone. A page that reads pins itself
  /// takes it before it asks, and hands it over with what it read: no clock,
  /// since a pin's time is the server's and the phone's may be off.
  int get mark => _mark;
  int _mark = 0;

  /// Every pin loaded so far.
  Iterable<MapPin> get pins => _pins.values;

  /// Whether [dogId] can be on a walk: it has a pin here and is no pet.
  bool isStop(String dogId) => switch (_pins[dogId]) {
        null => false,
        final pin => pin.kind != DogKind.pet,
      };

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
      if (_isForgotten(p)) continue;
      _pins[p.dogId] = p;
    }
    _loadedAt[prefix] = now;
  }

  /// A forgotten dog's pin stays out unless it was placed again since (a
  /// restored dog put back on the map).
  bool _isForgotten(MapPin p) {
    final at = _forgotten[p.dogId];
    return at != null && !p.seenAt.isAfter(at);
  }

  bool _changedSince(String dogId, int asOf) =>
      (_changedAt[dogId] ?? 0) > asOf;

  /// Takes a pin another page read at [asOf], so the map knows where that dog
  /// is. False when the dog changed on this phone since. Read after it was
  /// forgotten, it is back: restored on another phone.
  bool keep(MapPin pin, {required int asOf}) {
    if (_changedSince(pin.dogId, asOf)) return false;
    _forgotten.remove(pin.dogId);
    _pins[pin.dogId] = pin;
    return true;
  }

  /// Another page read every pin under [cells] at [asOf]: of the dogs already
  /// here, those that moved move, and those that are gone go.
  void refresh(Iterable<String> cells, Iterable<MapPin> pins,
      {required int asOf}) {
    final read = {for (final p in pins) p.dogId: p};
    for (final old in _pins.values.toList()) {
      if (_changedSince(old.dogId, asOf)) continue;
      final now = read[old.dogId];
      if (now != null) {
        _pins[old.dogId] = now;
      } else if (cells.any(old.cell.startsWith)) {
        _pins.remove(old.dogId);
      }
    }
    notifyListeners();
  }

  /// Whether [dogId] was taken off the map on this phone.
  bool forgot(String dogId) => _forgotten.containsKey(dogId);

  /// Takes [dogId]'s pin off the map now: the dog was archived or deleted.
  void forget(String dogId, {DateTime? at}) {
    _forgotten[dogId] = at ?? DateTime.now();
    _changedAt[dogId] = ++_mark;
    _pins.remove(dogId);
    notifyListeners();
  }

  /// [dogId] is back (undo, restore): its pin may show again. Asked for also
  /// when this cache never heard it was gone: archived before the app was
  /// started, or on another phone.
  void remember(String dogId) {
    _forgotten.remove(dogId);
    changed(dogId);
  }

  /// [dogId] was added, moved, edited or, with [off], switched off the map on
  /// this phone: what was loaded is from before that, and the map asks again
  /// at once. An archived dog that is edited stays off the map.
  void changed(String dogId, {bool off = false}) {
    if (off) _pins.remove(dogId);
    _changedAt[dogId] = ++_mark;
    _changes++;
    expire();
    notifyListeners();
  }

  /// How often something [changed]: an answer asked for before the last time
  /// is out of date.
  int get changes => _changes;
  int _changes = 0;

  /// Forget when things were loaded (pull to retry); the pins stay drawn.
  void expire() {
    _loadedAt.clear();
    _complete.clear();
  }
}

/// The map's pins for the session: one cache, so removing a dog anywhere in
/// the app takes its pin off the map.
final pinCacheProvider = Provider<PinCache>((ref) {
  final cache = PinCache();
  ref.onDispose(cache.dispose);
  return cache;
});
