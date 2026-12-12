import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/location/photo_location.dart';

// ADR-0029: a gallery scan sends the cell its photo was taken in, read from the
// photo's own EXIF GPS before normalization strips it (ADR-0014). Only a
// geohash-5 cell (~4.9 km) ever comes out.

/// A JPEG tagged the way a phone camera tags it: refs as ASCII, coordinates
/// as rationals ([img.IfdValueRational], see image_pipeline_test.dart).
Uint8List _photo({
  String? latRef,
  img.IfdValue? lat,
  String? lonRef,
  img.IfdValue? lon,
}) {
  final image = img.Image(width: 64, height: 48);
  img.fill(image, color: img.ColorRgb8(180, 140, 90));
  image.exif.imageIfd['Make'] = 'TestPhone';
  if (latRef != null) image.exif.gpsIfd[0x1] = img.IfdValueAscii(latRef);
  if (lat != null) image.exif.gpsIfd[0x2] = lat;
  if (lonRef != null) image.exif.gpsIfd[0x3] = img.IfdValueAscii(lonRef);
  if (lon != null) image.exif.gpsIfd[0x4] = lon;
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}

img.IfdValue _deg(double value) =>
    img.IfdValueRational((value * 10000).round(), 10000);

void main() {
  test('a Bengaluru photo gives its geohash-5 cell', () {
    final bytes = _photo(
      latRef: 'N',
      lat: _deg(12.97),
      lonRef: 'E',
      lon: _deg(77.5933),
    );
    expect(photoPlace(bytes)?.geohash, 'tdr1v');
  });

  test('south and west references flip the sign', () {
    final sydney = _photo(
      latRef: 'S',
      lat: _deg(33.8568),
      lonRef: 'E',
      lon: _deg(151.2153),
    );
    final newYork = _photo(
      latRef: 'N',
      lat: _deg(40.6892),
      lonRef: 'W',
      lon: _deg(74.0445),
    );
    expect(photoPlace(sydney)?.geohash, 'r3gx2');
    expect(photoPlace(newYork)?.geohash, 'dr5r7');
  });

  test('only a five-character cell leaves, never the coordinate', () {
    final place = photoPlace(
      _photo(latRef: 'N', lat: _deg(12.97), lonRef: 'E', lon: _deg(77.5933)),
    );
    expect(place?.geohash, hasLength(5));
    expect('$place', isNot(contains('12.9')));
  });

  test('a photo without GPS gives no location', () {
    expect(photoPlace(_photo()), isNull);
    expect(photoPlace(_photo(latRef: 'N', lat: _deg(12.97))), isNull);
  });

  test('a camera that had no fix (0, 0) gives no location', () {
    final bytes = _photo(latRef: 'N', lat: _deg(0), lonRef: 'E', lon: _deg(0));
    expect(photoPlace(bytes), isNull);
  });

  test('out-of-range or broken values give no location, never an error', () {
    final tooFar = _photo(
      latRef: 'N',
      lat: _deg(123),
      lonRef: 'E',
      lon: _deg(77),
    );
    final zeroDenominator = _photo(
      latRef: 'N',
      lat: img.IfdValueRational(12, 0),
      lonRef: 'E',
      lon: _deg(77),
    );
    expect(photoPlace(tooFar), isNull);
    expect(photoPlace(zeroDenominator), isNull);
    expect(photoPlace(Uint8List.fromList([1, 2, 3, 4])), isNull);
    expect(photoPlace(Uint8List(0)), isNull);
  });

  test('the cell is read before normalization, which still strips the GPS', () {
    final original = _photo(
      latRef: 'N',
      lat: _deg(12.97),
      lonRef: 'E',
      lon: _deg(77.5933),
    );
    expect(photoPlace(original)?.geohash, 'tdr1v');
    final uploaded = normalizeImage(original);
    expect(photoPlace(uploaded), isNull);
    expect(img.decodeJpg(uploaded)!.exif.gpsIfd.data, isEmpty);
  });
}
