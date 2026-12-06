import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/map/map_pin.dart';

void main() {
  final seen = DateTime.utc(2026, 11, 1);

  MapPin street({String id = 'dog-1', DateTime? expireAt}) => MapPin(
        dogId: id,
        cell: 'tdr1v9q',
        kind: DogKind.street,
        name: 'Moti',
        seenAt: seen,
        expireAt: expireAt ?? seen.add(MapPin.lifetime),
      );

  test('reads a stored pin', () {
    final pin = MapPin.fromMap('dog-1', {
      'cell': 'tdr1v9q',
      'kind': 'street',
      'name': 'Moti',
      'seenAt': Timestamp.fromDate(seen),
      'expireAt': Timestamp.fromDate(seen.add(MapPin.lifetime)),
    })!;
    expect(pin.kind, DogKind.street);
    expect(pin.cell, 'tdr1v9q');
    expect(pin.expireAt!.isAtSameMomentAs(seen.add(MapPin.lifetime)), isTrue);
  });

  test('leaves off a pin it cannot read', () {
    expect(MapPin.fromMap('x', {'cell': 'tdr1v9q', 'kind': 'cat'}), isNull);
    expect(
      MapPin.fromMap('x', {'kind': 'pet', 'name': 'Coco'}),
      isNull,
    );
  });

  test("an older build's street pin is full strength for a week, then fades",
      () {
    final pin = street();
    expect(pin.isFadedAt(seen.add(const Duration(days: 6))), isFalse);
    expect(pin.isFadedAt(seen.add(const Duration(days: 8))), isTrue);
  });

  test('a street pin placed from where the dog lives never fades or expires',
      () {
    final pin = MapPin(
      dogId: 'dog-3',
      cell: 'tdr1v9q',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: seen,
    );
    final later = seen.add(const Duration(days: 400));
    expect(pin.isShownAt(later), isTrue);
    expect(pin.isFadedAt(later), isFalse);
  });

  test("an older build's street pin is hidden once it expires", () {
    final pin = street();
    expect(pin.isShownAt(seen.add(const Duration(days: 27))), isTrue);
    expect(pin.isShownAt(seen.add(const Duration(days: 29))), isFalse);
  });

  test('a pet pin never fades or expires', () {
    final pet = MapPin(
      dogId: 'dog-2',
      cell: 'tdr1v9',
      kind: DogKind.pet,
      name: 'Coco',
      seenAt: seen,
    );
    final later = seen.add(const Duration(days: 400));
    expect(pet.isShownAt(later), isTrue);
    expect(pet.isFadedAt(later), isFalse);
  });

  // Metres between two points, flat-earth: fine over a few hundred metres.
  double metres(double lat1, double lon1, double lat2, double lon2) {
    const m = 111195.0;
    final dy = (lat2 - lat1) * m;
    final dx = (lon2 - lon1) * m * math.cos(lat1 * math.pi / 180);
    return math.sqrt(dx * dx + dy * dy);
  }

  test('a pin is drawn at its cell centre (within 3 m), the same every time',
      () {
    for (final cellId in ['tdr1v9qp', 'tdr1v9q', 'tdr1v9']) {
      final c = decodeGeohash(cellId);
      for (final id in ['a', 'b', 'dog-123', 'zzzzzzzzzzzzzzzzzzzz']) {
        final pin = MapPin(
          dogId: id,
          cell: cellId,
          kind: DogKind.street,
          name: 'Moti',
          seenAt: DateTime.utc(2026, 11, 1),
        );
        final at = pin.drawnAt;
        expect(metres(at.lat, at.lon, c.centreLatitude, c.centreLongitude),
            lessThanOrEqualTo(3));
        expect(pin.drawnAt, at);
      }
    }
  });

  test('the circle is 100 m round the pin, closed, 64 points', () {
    const lat = 12.9719, lon = 77.6412;
    final ring = circleRing(lat, lon);
    expect(kPinAreaMetres, 100);
    expect(ring, hasLength(65));
    expect(ring.first, ring.last);
    for (final p in ring) {
      expect(metres(lat, lon, p[1], p[0]), closeTo(100, 1));
    }
  });

  test('a seeded circle is drawn by hand: 96-104 m, closed, its own', () {
    const lat = 12.9719, lon = 77.6412;
    final ring = circleRing(lat, lon, seed: 'dog-1');
    expect(ring, hasLength(65));
    expect(ring.first, ring.last);
    final d = [for (final p in ring) metres(lat, lon, p[1], p[0])];
    for (final m in d) {
      expect(m, inInclusiveRange(95, 105));
    }
    // It wobbles, the same way every time, and differently per dog.
    expect(d.reduce(math.max) - d.reduce(math.min), greaterThan(2));
    expect(circleRing(lat, lon, seed: 'dog-1'), ring);
    expect(circleRing(lat, lon, seed: 'dog-2'), isNot(ring));
  });

  test('older pins are read; today\'s are geohash-8 for both kinds', () {
    for (final k in DogKind.values) {
      expect(k.pinPrecision, 8);
      expect(k.isPinCell('tdr1v9qp'), isTrue);
      expect(k.isPinCell('tdr1v'), isFalse);
      expect(k.isPinCell('tdr1v9qpx'), isFalse);
    }
    expect(DogKind.street.isPinCell('tdr1v9q'), isTrue);
    expect(DogKind.street.isPinCell('tdr1v9'), isFalse);
    expect(DogKind.pet.isPinCell('tdr1v9'), isTrue);
    expect(DogKind.pet.isPinCell('tdr1v9q'), isFalse);
  });

  test('pinCellAt: an older pin or an area becomes the geohash-8 cell at its '
      'centre', () {
    expect(pinCellAt('tdr1v9qp'), 'tdr1v9qp');
    expect(pinCellAt('tdr1v9qpxy'), 'tdr1v9qp');
    for (final old in ['tdr1v9q', 'tdr1v9', 'tdr1v']) {
      final cell = pinCellAt(old);
      expect(cell, hasLength(8));
      expect(cell, startsWith(old));
      final a = decodeGeohash(old), b = decodeGeohash(cell);
      expect(
          metres(a.centreLatitude, a.centreLongitude, b.centreLatitude,
              b.centreLongitude),
          lessThan(21));
    }
  });

  group('newPinFields', () {
    test('a street pin carries a server seenAt and no expiry', () {
      final f = newPinFields(
          cell: 'tdr1v9qp', kind: DogKind.street, name: 'Laddu');
      expect(f['cell'], 'tdr1v9qp');
      expect(f['kind'], 'street');
      expect(f['name'], 'Laddu');
      expect(f['seenAt'], isA<FieldValue>());
      expect(f.containsKey('expireAt'), isFalse);
      expect(f.containsKey('thumb'), isFalse);
    });

    test('a pet pin never expires', () {
      final f = newPinFields(
          cell: 'tdr1v9qp', kind: DogKind.pet, name: 'Bruno', thumb: 'x');
      expect(f.containsKey('expireAt'), isFalse);
      expect(f['thumb'], 'x');
    });

    test('only a geohash-8 cell is written, for either kind', () {
      for (final k in DogKind.values) {
        for (final bad in ['tdr1v9', 'tdr1v9q', 'tdr1v9qpx']) {
          expect(() => newPinFields(cell: bad, kind: k, name: 'L'),
              throwsArgumentError,
              reason: '$k $bad');
        }
      }
    });

    test('defaults: a street dog starts on the map, a pet does not', () {
      expect(DogKind.street.onMapByDefault, isTrue);
      expect(DogKind.pet.onMapByDefault, isFalse);
    });
  });
}
