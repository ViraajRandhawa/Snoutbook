import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'geohash.dart';

/// Where a gallery photo was taken, as the scan's geohash-5 cell, or null
/// (ADR-0029).
///
/// Read on the phone from the photo's own EXIF GPS **before** [normalizeImage]
/// strips it (ADR-0014): the coordinate is rounded to a ~4.9 km cell here and
/// only that cell is sent. A gallery photo says nothing about where the phone
/// is now, so a photo without GPS (a screenshot, a forwarded chat image, a
/// picker that removed it) sends no location rather than the current one.
///
/// Never throws: location is an accelerant, never a reason a scan fails.
String? photoGeohash(Uint8List bytes) {
  try {
    final exif = img.decodeJpgExif(bytes);
    if (exif == null) return null;
    final gps = exif.gpsIfd;
    final lat = _coordinate(gps[0x2], gps[0x1]);
    final lon = _coordinate(gps[0x4], gps[0x3]);
    if (lat == null || lon == null) return null;
    // (0, 0) is what a camera writes when it had no fix.
    if (lat.abs() > 90 || lon.abs() > 180 || (lat == 0 && lon == 0)) {
      return null;
    }
    return encodeGeohash(lat, lon);
  } on Object {
    return null;
  }
}

/// Degrees from EXIF's degrees/minutes/seconds rationals and N/S/E/W ref.
double? _coordinate(img.IfdValue? value, img.IfdValue? ref) {
  if (value == null || value.length == 0) return null;
  // package:image reads n/0 as 0, which would be a real-looking 0°.
  if (value is img.IfdValueRational &&
      value.value.any((r) => r.denominator == 0)) {
    return null;
  }
  const scale = [1.0, 60.0, 3600.0];
  var degrees = 0.0;
  for (var i = 0; i < value.length && i < scale.length; i++) {
    final part = value.toDouble(i);
    if (!part.isFinite) return null;
    degrees += part / scale[i];
  }
  final hemisphere = (ref?.toString() ?? '').trim().toUpperCase();
  return hemisphere.startsWith('S') || hemisphere.startsWith('W')
      ? -degrees
      : degrees;
}
