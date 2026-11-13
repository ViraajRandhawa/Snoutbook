/// Geohash encoding — pure Dart, no plugin, so it is unit-testable in the VM.
///
/// Snoutbook only ever encodes at **precision 5** (~4.9 km cell). That coarseness is
/// the privacy design, not a limitation: a geohash-5 says "this part of town" and
/// cannot say more, so the app never holds a trackable position for a dog or a
/// person ([ADR-0008], [security.md](../../../../docs/02-architecture/security.md)
/// § privacy commitments). A precise coordinate is read from the device, reduced
/// here, and the precise value is discarded without ever being stored or sent.
library;

const String _base32 = '0123456789bcdefghjkmnpqrstuvwxyz';

/// The one precision Snoutbook uses. Changing it changes what the product promises
/// about location, so it is a constant with a decision behind it, not a default.
const int kGeohashPrecision = 5;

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
