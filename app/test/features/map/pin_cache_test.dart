import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/pin_cache.dart';

final _t0 = DateTime.utc(2026, 11, 16, 12);

MapPin _pin(String id, String cell) => MapPin(
      dogId: id,
      cell: cell,
      kind: DogKind.street,
      name: id,
      seenAt: _t0,
      expireAt: _t0.add(MapPin.lifetime),
    );

MapBox _inside(String cell) {
  final c = decodeGeohash(cell);
  return (
    south: c.south + 1e-4,
    west: c.west + 1e-4,
    north: c.north - 1e-4,
    east: c.east - 1e-4,
  );
}

void main() {
  test('a street-level view is asked for at geohash-5', () {
    final cells = PinCache().cellsFor(_inside('tdr1v'))!;
    expect(cells, {'tdr1v'});
  });

  test('zoomed out to a state or all of India it still finds a few cells', () {
    final cache = PinCache();
    final karnataka =
        cache.cellsFor((south: 11.5, west: 74.0, north: 18.5, east: 78.6))!;
    expect(karnataka.length, lessThanOrEqualTo(6));
    expect(karnataka.first.length, lessThan(5));
    final india =
        cache.cellsFor((south: 6.0, west: 68.0, north: 36.0, east: 97.5))!;
    expect(india.length, lessThanOrEqualTo(6));
    expect(india.every((c) => c.length <= 2), isTrue);
  });

  test('a prefix that came back whole serves every view inside it', () {
    final cache = PinCache();
    cache.put('tdr', [_pin('moti', 'tdr1vxy')], _t0);
    expect(cache.toLoad({'tdr1v', 'tdr1w'}, _t0), isEmpty);
    expect(cache.pins.map((p) => p.dogId), ['moti']);
  });

  test('a prefix that hit the limit is a sample: zooming in asks again', () {
    final cache = PinCache(limit: 2);
    cache.put('tdr', [_pin('a', 'tdr1vxy'), _pin('b', 'tdr2abc')], _t0);
    expect(cache.toLoad({'tdr1v'}, _t0), ['tdr1v']);
    // The prefix itself is not asked for again while fresh.
    expect(cache.toLoad({'tdr'}, _t0), isEmpty);
  });

  test('after ten minutes everything is asked for again', () {
    final cache = PinCache();
    cache.put('tdr1v', [], _t0);
    expect(cache.toLoad({'tdr1v'}, _t0.add(const Duration(minutes: 9))),
        isEmpty);
    expect(cache.toLoad({'tdr1v'}, _t0.add(const Duration(minutes: 10))),
        ['tdr1v']);
  });

  test('a whole prefix drops pins that are gone, keeps others', () {
    final cache = PinCache();
    cache.put('tdr1v', [_pin('moti', 'tdr1vxy')], _t0);
    cache.put('tdr1w', [_pin('coco', 'tdr1wab')], _t0);
    cache.put('tdr1v', [], _t0.add(const Duration(minutes: 11)));
    expect(cache.pins.map((p) => p.dogId), ['coco']);
  });

  test('retry forgets the times but keeps the pins drawn', () {
    final cache = PinCache();
    cache.put('tdr1v', [_pin('moti', 'tdr1vxy')], _t0);
    cache.expire();
    expect(cache.toLoad({'tdr1v'}, _t0), ['tdr1v']);
    expect(cache.pins, hasLength(1));
  });
}
