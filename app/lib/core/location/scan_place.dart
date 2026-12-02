import 'geohash.dart';

/// Where a scanned dog is: the phone's position, the place in a gallery
/// photo's EXIF, or a spot put on the map. It exists on the phone for as long
/// as the scan is on screen and is never stored, logged or sent; only
/// [geohash], the ~4.9 km cell, goes to the service (ADR-0008, ADR-0038).
class ScanPlace {
  const ScanPlace({
    required this.lat,
    required this.lon,
    this.accuracyMetres = 0,
    this.fromPhone = false,
  });

  /// The middle of [cell] (a spot picked on the map is a cell).
  factory ScanPlace.ofCell(String cell) {
    final c = decodeGeohash(cell);
    return ScanPlace(lat: c.centreLatitude, lon: c.centreLongitude);
  }

  final double lat;
  final double lon;

  /// How far off the fix may be.
  final double accuracyMetres;

  /// The phone's own position now, rather than a photo's or a picked spot.
  final bool fromPhone;

  /// Above this a fix can't tell one street from the next ("Precise" off on
  /// iOS gives several kilometres), so nothing is ranked by it.
  static const maxAccuracyMetres = 500.0;

  bool get isExact => accuracyMetres <= maxAccuracyMetres;

  String get geohash => encodeGeohash(lat, lon);

  // No toString with the position: it must not end up in a log.
}
