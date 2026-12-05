/// Geohash encoding and decoding — pure Dart, no plugin, so it is unit-testable
/// in the VM.
///
/// Every location Snoutbook keeps is a geohash cell, never a coordinate. A
/// precise reading is taken from the device, reduced here, and the precise value
/// is discarded without ever being stored or sent. Three precisions are used,
/// each with a decision behind it:
///
/// - **5** (~4.9 km): a dog's matching area, `approxLocation` ([ADR-0008]).
/// - **8** (~38 × 19 m): a dog's map pin, street dog or pet: the spot its
///   person chose, shown to others as a 100 m circle around it ([ADR-0033]).
///   Older builds stored 7 (street, ~150 m) and 6 (pet, ~1 km) ([ADR-0023]);
///   those pins are still read and shown.
///
/// `firestore.rules` enforces the map-pin lengths; see
/// [security.md](../../../../docs/02-architecture/security.md) § privacy
/// commitments.
library;

const String _base32 = '0123456789bcdefghjkmnpqrstuvwxyz';

/// The matching-area precision ([ADR-0008]). Changing any of these changes what
/// the product promises about location, so they are constants with decisions
/// behind them, not defaults.
const int kGeohashPrecision = 5;

/// A dog's map pin, street dog or pet: about 38 × 19 m, so the pin sits where
/// its person put it and the 100 m circle drawn around it is centred on that
/// spot ([ADR-0033]).
const int kPinPrecision = 8;

/// What older builds stored for a street dog's pin (~150 m, [ADR-0023]).
const int kLegacyStreetPinPrecision = 7;

/// What older builds stored for a pet's pin (~1.2 × 0.6 km, [ADR-0023]).
const int kLegacyPetPinPrecision = 6;

/// Encodes [latitude]/[longitude] as a geohash of [precision] characters.
///
/// Standard geohash: alternating longitude/latitude binary subdivision, five bits
/// per base-32 character.
String encodeGeohash(
  double latitude,
  double longitude, {
  int precision = kGeohashPrecision,
}) {
  // Real checks, not `assert` (BUG-023). Asserts are stripped from release
  // builds, so out-of-range input silently produced a *wrong cell* in exactly
  // the build users run — and a wrong cell is a wrong "usually seen around
  // here", which is a claim about a dog. Throwing means a bad reading fails
  // loudly at the one call site that produces it, where it degrades to "no
  // location" rather than to a confident lie.
  if (precision <= 0) {
    throw ArgumentError.value(precision, 'precision', 'must be positive');
  }
  if (latitude.isNaN || latitude < -90 || latitude > 90) {
    throw ArgumentError.value(latitude, 'latitude', 'must be within -90..90');
  }
  if (longitude.isNaN || longitude < -180 || longitude > 180) {
    throw ArgumentError.value(longitude, 'longitude', 'must be within -180..180');
  }

  var latMin = -90.0, latMax = 90.0;
  var lonMin = -180.0, lonMax = 180.0;
  final buffer = StringBuffer();

  var bits = 0;
  var bitCount = 0;
  var even = true;

  // `>=` at the midpoint, not `>`: an exact boundary value belongs to the upper
  // cell by the geohash convention. This must stay identical to the service's
  // encoder (ai-service/app/pipeline/geo.py) — the app encodes and the service
  // decodes, so a disagreement here would be a silent, one-cell-wide bug.
  while (buffer.length < precision) {
    if (even) {
      final mid = (lonMin + lonMax) / 2;
      if (longitude >= mid) {
        bits = (bits << 1) | 1;
        lonMin = mid;
      } else {
        bits = bits << 1;
        lonMax = mid;
      }
    } else {
      final mid = (latMin + latMax) / 2;
      if (latitude >= mid) {
        bits = (bits << 1) | 1;
        latMin = mid;
      } else {
        bits = bits << 1;
        latMax = mid;
      }
    }
    even = !even;
    bitCount++;
    if (bitCount == 5) {
      buffer.write(_base32[bits]);
      bits = 0;
      bitCount = 0;
    }
  }
  return buffer.toString();
}

/// A geohash cell's bounds, in degrees.
class GeohashCell {
  const GeohashCell(this.south, this.west, this.north, this.east);

  final double south, west, north, east;

  double get centreLatitude => (south + north) / 2;
  double get centreLongitude => (west + east) / 2;
}

/// The bounds of [geohash]. Throws [FormatException] on a character outside
/// the geohash alphabet or an empty string.
GeohashCell decodeGeohash(String geohash) {
  if (geohash.isEmpty) throw const FormatException('empty geohash');
  var latMin = -90.0, latMax = 90.0;
  var lonMin = -180.0, lonMax = 180.0;
  var even = true;
  for (final ch in geohash.split('')) {
    final value = _base32.indexOf(ch);
    if (value < 0) throw FormatException('not a geohash character', geohash);
    for (var bit = 4; bit >= 0; bit--) {
      final on = (value >> bit) & 1 == 1;
      if (even) {
        final mid = (lonMin + lonMax) / 2;
        if (on) {
          lonMin = mid;
        } else {
          lonMax = mid;
        }
      } else {
        final mid = (latMin + latMax) / 2;
        if (on) {
          latMin = mid;
        } else {
          latMax = mid;
        }
      }
      even = !even;
    }
  }
  return GeohashCell(latMin, lonMin, latMax, lonMax);
}

/// The cells of [precision] that cover the box [south]..[north] ×
/// [west]..[east], or null if that takes more than [max] cells (the caller
/// should ask the person to zoom in). A box that crosses the antimeridian
/// returns null too; Snoutbook's dogs are nowhere near it.
Set<String>? geohashesCovering({
  required double south,
  required double west,
  required double north,
  required double east,
  required int precision,
  int max = 9,
}) {
  if (west > east || south > north) return null;
  final lonBits = (precision * 5 + 1) ~/ 2;
  final latBits = (precision * 5) ~/ 2;
  final cellW = 360 / (1 << lonBits);
  final cellH = 180 / (1 << latBits);
  final cols = ((east + 180) / cellW).floor() - ((west + 180) / cellW).floor() + 1;
  final rows = ((north + 90) / cellH).floor() - ((south + 90) / cellH).floor() + 1;
  if (cols * rows > max) return null;
  final out = <String>{};
  for (var r = 0; r < rows; r++) {
    final lat = (south + r * cellH).clamp(-90.0, 90.0);
    for (var c = 0; c < cols; c++) {
      final lon = (west + c * cellW).clamp(-180.0, 180.0);
      out.add(encodeGeohash(lat, lon, precision: precision));
    }
  }
  return out;
}
