import 'dart:math' as math;

import '../../../data/map/map_pin.dart';

/// A point on the map, in degrees.
typedef WalkPoint = ({double lat, double lon});

/// A walk visits at most this many dogs (Round 3 brief): enough for an
/// afternoon, few enough that the order is worked out on the phone at once.
const kMaxWalkStops = 10;

/// Streets don't run straight from dog to dog. Walking distance in a city is
/// commonly about 1.2-1.4 times the straight line, so the walk says "about"
/// and uses 1.3 ([ADR-0028]).
const kStreetFactor = 1.3;

/// An easy pace with a dog in mind: 4.5 km/h.
const kWalkMetresPerMinute = 75.0;

/// Straight-line (great-circle) distance in metres.
double metresBetween(WalkPoint a, WalkPoint b) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat);
  final dLon = rad(b.lon - a.lon);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.lat)) *
          math.cos(rad(b.lat)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)));
}

/// The order to visit [stops] in, starting at [start] and ending at the last
/// stop (no way back): the shortest such walk, in straight lines. Indexes
/// into [stops].
///
/// The brief suggested nearest-neighbour + 2-opt; measured against every
/// order, 2-opt was more than 5% long on 1 small walk in 20 and up to a third
/// long at worst. With [kMaxWalkStops] dogs the exact answer (Held-Karp: the
/// best walk ending at each dog, for each set of dogs) is 10 × 2^10 states,
/// instant on a phone, so the walk is simply the shortest ([ADR-0028]).
/// Nothing is sent anywhere.
List<int> walkOrder(WalkPoint start, List<WalkPoint> stops) {
  final n = stops.length;
  if (n <= 1) return [for (var i = 0; i < n; i++) i];
  assert(n <= 16, 'exact search is for short walks');
  final full = (1 << n) - 1;
  final from = [for (final s in stops) metresBetween(start, s)];
  final between = [
    for (final a in stops) [for (final b in stops) metresBetween(a, b)],
  ];
  // best[mask][j]: the shortest walk from start over the dogs in mask,
  // ending at dog j (in mask); prev[mask][j]: the dog before j on it.
  final best = List.generate(1 << n, (_) => List.filled(n, double.infinity));
  final prev = List.generate(1 << n, (_) => List.filled(n, -1));
  for (var j = 0; j < n; j++) {
    best[1 << j][j] = from[j];
  }
  for (var mask = 1; mask <= full; mask++) {
    for (var j = 0; j < n; j++) {
      final here = best[mask][j];
      if (here == double.infinity) continue;
      for (var k = 0; k < n; k++) {
        if (mask & (1 << k) != 0) continue;
        final next = mask | (1 << k);
        final d = here + between[j][k];
        if (d < best[next][k]) {
          best[next][k] = d;
          prev[next][k] = j;
        }
      }
    }
  }
  var end = 0;
  for (var j = 1; j < n; j++) {
    if (best[full][j] < best[full][end]) end = j;
  }
  final order = <int>[];
  var mask = full;
  var j = end;
  while (j >= 0) {
    order.add(j);
    final p = prev[mask][j];
    mask &= ~(1 << j);
    j = p;
  }
  return order.reversed.toList();
}

/// A dog on the walk: where its pin is drawn (its cell, so "around here").
class WalkStop {
  const WalkStop({
    required this.dogId,
    required this.name,
    required this.at,
  });

  WalkStop.fromPin(MapPin pin)
      : dogId = pin.dogId,
        name = pin.name,
        at = pin.drawnAt;

  final String dogId;
  final String name;
  final WalkPoint at;
}

/// A planned walk: from where you are, past each dog, in the best order
/// found. Straight lines between stops; turn-by-turn is the maps app's job
/// ([ADR-0028]: no free street routing allows an app to use it).
class DogWalk {
  DogWalk._(this.start, this.stops);

  /// Puts [stops] in walking order from [start].
  factory DogWalk.plan(WalkPoint start, List<WalkStop> stops) {
    assert(stops.length <= kMaxWalkStops);
    final order = walkOrder(start, [for (final s in stops) s.at]);
    return DogWalk._(start, List.unmodifiable([for (final i in order) stops[i]]));
  }

  /// Where the walk starts: your rough position, held in memory only.
  final WalkPoint start;

  /// The dogs, in walking order.
  final List<WalkStop> stops;

  /// The trail: start, then each stop.
  List<WalkPoint> get path => [start, for (final s in stops) s.at];

  /// Straight-line metres from start past every stop.
  double get straightMetres {
    var m = 0.0;
    final pts = path;
    for (var i = 1; i < pts.length; i++) {
      m += metresBetween(pts[i - 1], pts[i]);
    }
    return m;
  }

  /// A rough walking distance on streets.
  double get walkMetres => straightMetres * kStreetFactor;

  /// Minutes on foot at an easy pace, not counting time with the dogs.
  int get minutes => (walkMetres / kWalkMetresPerMinute).ceil();

  /// Walking directions in Apple Maps: the stops as waypoints, the last as
  /// the destination, mode walking. No source, so Maps starts from where the
  /// phone is: your position never goes into the link. Unified Maps URLs
  /// (iOS 18.4+).
  Uri appleMapsUri() {
    String ll(WalkPoint p) =>
        '${p.lat.toStringAsFixed(5)},${p.lon.toStringAsFixed(5)}';
    return Uri.https('maps.apple.com', '/directions', {
      'destination': ll(stops.last.at),
      if (stops.length > 1)
        'waypoint': [for (final s in stops.take(stops.length - 1)) ll(s.at)],
      'mode': 'walking',
    });
  }

  /// The same walk in Google Maps, for Android, where an Apple Maps link only
  /// opens a web page. No origin either: Maps starts from where the phone is.
  Uri googleMapsUri() {
    String ll(WalkPoint p) =>
        '${p.lat.toStringAsFixed(5)},${p.lon.toStringAsFixed(5)}';
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': ll(stops.last.at),
      if (stops.length > 1)
        'waypoints':
            [for (final s in stops.take(stops.length - 1)) ll(s.at)].join('|'),
      'travelmode': 'walking',
    });
  }
}

/// "about 650 m", "about 2.4 km".
String walkDistanceLabel(double metres) {
  if (metres < 950) {
    final m = math.max(50, (metres / 50).round() * 50);
    return 'about $m m';
  }
  return 'about ${(metres / 1000).toStringAsFixed(1)} km';
}

/// "about 5 min", "about 25 min", "about 1 h 20 min".
String walkTimeLabel(int minutes) {
  final m = math.max(5, (minutes / 5).round() * 5);
  if (m < 60) return 'about $m min';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? 'about $h h' : 'about $h h $r min';
}
