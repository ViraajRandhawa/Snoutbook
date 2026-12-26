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

  group('forget (a dog archived or deleted on this phone)', () {
    test('takes the pin off at once and tells the map', () {
      final cache = PinCache()
        ..put('tdr1v', [_pin('moti', 'tdr1vab'), _pin('bruno', 'tdr1vcd')], _t0);
      var told = 0;
      cache.addListener(() => told++);
      cache.forget('moti', at: _t0.add(const Duration(minutes: 1)));
      expect(cache.pins.map((p) => p.dogId), ['bruno']);
      expect(cache.forgot('moti'), isTrue);
      expect(told, 1);
    });

    test('a stale answer that still holds the pin can’t bring it back', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      cache.forget('moti', at: _t0.add(const Duration(minutes: 1)));
      // Firestore's answer was older than the removal and still had the
      // dog: it stays off anyway.
      cache.put('tdr1', [_pin('moti', 'tdr1vab')], _t0);
      expect(cache.pins, isEmpty);
    });

    test('a pin placed again after it (a restored dog) comes back', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      cache.forget('moti', at: _t0.add(const Duration(minutes: 1)));
      final again = MapPin(
        dogId: 'moti',
        cell: 'tdr1vab',
        kind: DogKind.street,
        name: 'moti',
        seenAt: _t0.add(const Duration(hours: 1)),
      );
      cache.put('tdr1v', [again], _t0.add(const Duration(hours: 1)));
      expect(cache.pins.single.seenAt, again.seenAt);
    });

    test('remember (undo, restore) lets it back and reloads the area', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      cache.forget('moti', at: _t0.add(const Duration(minutes: 1)));
      cache.remember('moti');
      expect(cache.forgot('moti'), isFalse);
      expect(cache.toLoad({'tdr1v'}, _t0), ['tdr1v']);
      cache.put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      expect(cache.pins.single.dogId, 'moti');
    });
  });

  group('changed (a dog added, moved or edited on this phone, sb49)', () {
    test('asks for every area again, keeps the pins drawn, tells the map', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      var told = 0;
      cache.addListener(() => told++);
      cache.changed('moti');
      expect(cache.toLoad({'tdr1v'}, _t0), ['tdr1v']);
      expect(cache.pins.single.dogId, 'moti');
      expect((told, cache.changes), (1, 1));
    });

    test('restored after a restart: the map asks again (sb49)', () {
      // Archived in an earlier run or on another phone, so this cache never
      // heard of it, and its area was loaded without it.
      final cache = PinCache()..put('tdr1v', const [], _t0);
      expect(cache.toLoad(['tdr1v'], _t0), isEmpty);
      cache.remember('moti');
      expect(cache.toLoad(['tdr1v'], _t0), ['tdr1v']);
    });

    test('an archived dog that is edited stays off the map', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      cache.forget('moti', at: _t0.add(const Duration(minutes: 1)));
      cache.changed('moti');
      cache.put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      expect(cache.pins, isEmpty);
    });

    test('another page\'s pin is kept unless the dog changed since', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      final before = cache.mark;
      cache
        ..changed('moti', off: true)
        ..forget('kali');
      for (final id in ['moti', 'kali']) {
        expect(cache.keep(_pin(id, 'tdr1vab'), asOf: before), isFalse);
      }
      expect(cache.pins, isEmpty);
      expect(cache.keep(_pin('bruno', 'tdr1vab'), asOf: before), isTrue);
      expect(cache.keep(_pin('moti', 'tdr1vab'), asOf: cache.mark), isTrue);
    });

    test('another page\'s look moves and removes what is here, adds nothing', () {
      final cache = PinCache()
        ..put('tdr1v', [
          _pin('moves', 'tdr1vab'),
          _pin('gone', 'tdr1vab'),
          _pin('edited', 'tdr1vab'),
        ], _t0)
        ..put('tdr2v', [_pin('elsewhere', 'tdr2vab')], _t0);
      final before = cache.mark;
      cache
        ..changed('edited')
        ..refresh(['tdr1v'], [_pin('moves', 'tdr1vcd'), _pin('new', 'tdr1vab')],
            asOf: before);
      expect({for (final p in cache.pins) p.dogId: p.cell}, {
        'moves': 'tdr1vcd',
        'edited': 'tdr1vab',
        'elsewhere': 'tdr2vab',
      });
    });

    test('switched off: the pin goes at once, and may come back', () {
      final cache = PinCache()..put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      cache.changed('moti', off: true);
      expect(cache.pins, isEmpty);
      expect(cache.forgot('moti'), isFalse);
      cache.put('tdr1v', [_pin('moti', 'tdr1vab')], _t0);
      expect(cache.pins.single.dogId, 'moti');
    });
  });
}
