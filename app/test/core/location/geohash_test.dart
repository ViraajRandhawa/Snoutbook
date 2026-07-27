import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';

/// The app encodes and the AI service decodes, so these expectations are
/// deliberately the *same* ones asserted in `ai-service/tests/test_geo.py`.
/// If the two encoders ever drift, a dog's home area silently lands in the wrong
/// cell and the geo signal quietly stops working — with nothing failing loudly.
void main() {
  const bengaluruLat = 12.9716;
  const bengaluruLon = 77.5946;
  const delhiLat = 28.6139;
  const delhiLon = 77.2090;

  group('encodeGeohash', () {
    test('matches known geohashes', () {
      expect(encodeGeohash(bengaluruLat, bengaluruLon), 'tdr1v');
      expect(encodeGeohash(delhiLat, delhiLon), 'ttnfu');
      // Exact boundary: belongs to the upper cell by the geohash convention.
      expect(encodeGeohash(0, 0), 's0000');
    });

    test('defaults to precision 5 — the coarseness IS the privacy promise', () {
      expect(kGeohashPrecision, 5);
      expect(encodeGeohash(bengaluruLat, bengaluruLon).length, 5);
    });

    test('longer precisions extend the same prefix', () {
      final coarse = encodeGeohash(bengaluruLat, bengaluruLon);
      final fine = encodeGeohash(bengaluruLat, bengaluruLon, precision: 8);
      expect(fine, startsWith(coarse));
    });

    test('nearby points share a cell, distant ones do not', () {
      // ~200 m apart: the whole point of a 4.9 km cell is that this collapses.
      expect(
        encodeGeohash(bengaluruLat, bengaluruLon),
        encodeGeohash(bengaluruLat + 0.001, bengaluruLon + 0.001),
      );
      expect(
        encodeGeohash(bengaluruLat, bengaluruLon),
        isNot(encodeGeohash(delhiLat, delhiLon)),
      );
    });

    test('handles the poles and the antimeridian without throwing', () {
      expect(encodeGeohash(90, 180).length, 5);
      expect(encodeGeohash(-90, -180).length, 5);
    });
  });
}
