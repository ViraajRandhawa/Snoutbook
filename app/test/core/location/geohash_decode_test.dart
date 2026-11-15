import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';

void main() {
  group('decodeGeohash', () {
    test('the cell holds the point it was encoded from', () {
      const lat = 12.9716, lon = 77.5946; // Bengaluru
      for (final p in [5, 6, 7]) {
        final c = decodeGeohash(encodeGeohash(lat, lon, precision: p));
        expect(lat, inInclusiveRange(c.south, c.north));
        expect(lon, inInclusiveRange(c.west, c.east));
      }
    });

    test('a street pin cell is about 150 m, a pet cell about 1.2 x 0.6 km', () {
      final street = decodeGeohash('tdr1v9q');
      expect((street.north - street.south) * 111000, closeTo(153, 5));
      final pet = decodeGeohash('tdr1v9');
      expect((pet.east - pet.west) * 111000, closeTo(1222, 20));
      expect((pet.north - pet.south) * 111000, closeTo(611, 10));
    });

    test('re-encoding the centre gives the same cell', () {
      for (final g in ['tdr1v9q', 'ttnfv2', 'u4pru']) {
        final c = decodeGeohash(g);
        expect(
          encodeGeohash(c.centreLatitude, c.centreLongitude,
              precision: g.length),
          g,
        );
      }
    });

    test('rejects characters outside the alphabet', () {
      expect(() => decodeGeohash('tdra'), throwsFormatException);
      expect(() => decodeGeohash(''), throwsFormatException);
    });

    test('pin precisions are the ones ADR-0023 fixes', () {
      expect(kStreetPinPrecision, 7);
      expect(kPetPinPrecision, 6);
    });
  });

  group('geohashesCovering', () {
    test('a box inside one cell is that cell', () {
      final c = decodeGeohash('tdr1v');
      final cells = geohashesCovering(
        south: c.south + 0.001,
        west: c.west + 0.001,
        north: c.north - 0.001,
        east: c.east - 0.001,
        precision: 5,
      );
      expect(cells, {'tdr1v'});
    });

    test('a box across a corner is the four cells around it', () {
      final c = decodeGeohash('tdr1v');
      final cells = geohashesCovering(
        south: c.north - 0.01,
        west: c.east - 0.01,
        north: c.north + 0.01,
        east: c.east + 0.01,
        precision: 5,
      )!;
      expect(cells, hasLength(4));
      expect(cells, contains('tdr1v'));
    });

    test('too wide a box asks to zoom in', () {
      expect(
        geohashesCovering(
          south: 12,
          west: 77,
          north: 13.5,
          east: 78.5,
          precision: 5,
          max: 6,
        ),
        isNull,
      );
    });
  });
}
