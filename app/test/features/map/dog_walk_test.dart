import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/map/application/dog_walk.dart';

// Central Bengaluru; ~111 m per 0.001° of latitude.
const _home = (lat: 12.9716, lon: 77.5946);

WalkPoint _north(double metres, {double east = 0}) => (
      lat: _home.lat + metres / 111195,
      lon: _home.lon + east / (111195 * math.cos(_home.lat * math.pi / 180)),
    );

double _length(WalkPoint start, List<WalkPoint> stops, List<int> order) {
  var m = 0.0;
  var at = start;
  for (final i in order) {
    m += metresBetween(at, stops[i]);
    at = stops[i];
  }
  return m;
}

/// Every order, for checking the planner on small walks.
Iterable<List<int>> _orders(List<int> xs) sync* {
  if (xs.length <= 1) {
    yield xs;
    return;
  }
  for (final x in xs) {
    for (final rest in _orders([...xs]..remove(x))) {
      yield [x, ...rest];
    }
  }
}

WalkStop _stop(String id, WalkPoint at) =>
    WalkStop(dogId: id, name: id, at: at);

void main() {
  test('distance: 1 km north is 1 km', () {
    expect(metresBetween(_home, _north(1000)), closeTo(1000, 1));
    expect(metresBetween(_home, _home), 0);
  });

  test('no dogs, or one, is trivial', () {
    expect(walkOrder(_home, []), isEmpty);
    expect(walkOrder(_home, [_north(300)]), [0]);
  });

  test('dogs along one street are walked in order, out and not back', () {
    final stops = [_north(900), _north(300), _north(600), _north(1200)];
    expect(walkOrder(_home, stops), [1, 2, 0, 3]);
  });

  test('takes the dog behind you on the way, not at the end', () {
    // Nearest-neighbour would go to the close dog behind you first, then come
    // all the way back past home.
    final stops = [
      _north(-150),
      _north(200),
      _north(400, east: 400),
      _north(0, east: 600),
    ];
    final order = walkOrder(_home, stops);
    final best = _orders([0, 1, 2, 3])
        .map((o) => _length(_home, stops, o))
        .reduce(math.min);
    expect(_length(_home, stops, order), closeTo(best, 0.01));
  });

  test('random walks of up to 10 dogs: each dog once, and the shortest order '
      '(checked against every order up to 7 dogs)', () {
    final r = math.Random(7);
    for (var trial = 0; trial < 60; trial++) {
      final n = 1 + r.nextInt(kMaxWalkStops);
      final stops = [
        for (var i = 0; i < n; i++)
          _north(r.nextDouble() * 2000 - 1000,
              east: r.nextDouble() * 2000 - 1000),
      ];
      final order = walkOrder(_home, stops);
      expect(order.toSet(), {for (var i = 0; i < n; i++) i});
      expect(order, hasLength(n));
      if (n <= 7) {
        final best = _orders([for (var i = 0; i < n; i++) i])
            .map((o) => _length(_home, stops, o))
            .reduce(math.min);
        expect(_length(_home, stops, order), closeTo(best, 0.01));
      }
    }
  });

  test('a planned walk: stops in order, path from you, distance and time',
      () {
    final walk = DogWalk.plan(_home, [
      _stop('far', _north(1000)),
      _stop('near', _north(500)),
    ]);
    expect(walk.stops.map((s) => s.dogId), ['near', 'far']);
    expect(walk.path.first, _home);
    expect(walk.straightMetres, closeTo(1000, 2));
    expect(walk.walkMetres, closeTo(1300, 3));
    expect(walk.minutes, 18); // 1.3 km at 75 m a minute
  });

  test('Apple Maps: walking, stops as waypoints, no start (your position '
      'stays on the phone)', () {
    final walk = DogWalk.plan(_home, [
      _stop('a', _north(300)),
      _stop('b', _north(600)),
      _stop('c', _north(900)),
    ]);
    final uri = walk.appleMapsUri();
    expect(uri.host, 'maps.apple.com');
    expect(uri.path, '/directions');
    expect(uri.queryParameters['mode'], 'walking');
    expect(uri.queryParametersAll['waypoint'], hasLength(2));
    expect(uri.queryParameters['destination'],
        '${_north(900).lat.toStringAsFixed(5)},'
        '${_north(900).lon.toStringAsFixed(5)}');
    expect(uri.queryParameters.containsKey('source'), isFalse);
    expect(uri.toString(), isNot(contains(_home.lat.toStringAsFixed(4))));
  });

  test('Google Maps: the same walk, no origin', () {
    final walk = DogWalk.plan(_home, [
      _stop('a', _north(300)),
      _stop('b', _north(600)),
      _stop('c', _north(900)),
    ]);
    final uri = walk.googleMapsUri();
    expect(uri.host, 'www.google.com');
    expect(uri.path, '/maps/dir/');
    final q = uri.queryParameters;
    expect(q['api'], '1');
    expect(q['travelmode'], 'walking');
    expect(q['waypoints']!.split('|'), hasLength(2));
    expect(q['destination'], startsWith(_north(900).lat.toStringAsFixed(5)));
    expect(q.containsKey('origin'), isFalse);
    expect(uri.toString(), isNot(contains(_home.lat.toStringAsFixed(4))));

    final one = DogWalk.plan(_home, [_stop('a', _north(300))]).googleMapsUri();
    expect(one.queryParameters.containsKey('waypoints'), isFalse);
  });

  test('one dog: just a destination', () {
    final uri = DogWalk.plan(_home, [_stop('a', _north(300))]).appleMapsUri();
    expect(uri.queryParametersAll['waypoint'], isNull);
    expect(uri.queryParameters['destination'], isNotNull);
  });

  test('labels say "about" and round', () {
    expect(walkDistanceLabel(12), 'about 50 m');
    expect(walkDistanceLabel(637), 'about 650 m');
    expect(walkDistanceLabel(2440), 'about 2.4 km');
    expect(walkTimeLabel(2), 'about 5 min');
    expect(walkTimeLabel(23), 'about 25 min');
    expect(walkTimeLabel(60), 'about 1 h');
    expect(walkTimeLabel(79), 'about 1 h 20 min');
  });
}
