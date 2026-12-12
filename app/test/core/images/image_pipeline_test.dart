import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';

// F004-T5: the privacy test. AC1 makes this normative — a GPS-tagged source
// image must come out of the pipeline with zero EXIF fields. If this test ever
// fails, the app is shipping location data (ADR-0014).

/// A synthetic "straight off a phone camera" JPEG: big, and EXIF-tagged with
/// GPS coordinates + device identity, the exact fields we must never upload.
Uint8List _gpsTaggedPhoto({int width = 4000, int height = 3000}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(180, 140, 90));

  image.exif.imageIfd['Make'] = 'TestPhone';
  image.exif.imageIfd['Model'] = 'TestPhone 15 Pro';
  // Explicit IfdValues: the string-keyed setter only handles tags in the
  // image-IFD table, so GPS entries assigned as plain lists are silently
  // dropped (verified against package:image 4.9).
  image.exif.gpsIfd[0x1] = img.IfdValueAscii('N');
  image.exif.gpsIfd[0x2] = img.IfdValueRational(12, 1); // ≈ Bengaluru
  image.exif.gpsIfd[0x3] = img.IfdValueAscii('E');
  image.exif.gpsIfd[0x4] = img.IfdValueRational(77, 1);

  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

void main() {
  test('fixture sanity: the source photo really does carry GPS EXIF', () {
    final source = img.decodeJpg(_gpsTaggedPhoto(width: 64, height: 48))!;
    expect(source.exif.gpsIfd.data, isNotEmpty);
    expect(source.exif.imageIfd.data, isNotEmpty);
  });

  test('normalize strips every EXIF field, including GPS', () {
    final out = normalizeImage(_gpsTaggedPhoto(width: 640, height: 480));

    final decoded = img.decodeJpg(out)!;
    expect(decoded.exif.gpsIfd.data, isEmpty,
        reason: 'GPS coordinates must never leave the device (ADR-0014)');
    expect(decoded.exif.imageIfd.data, isEmpty,
        reason: 'device identity must never leave the device');
    expect(decoded.exif.exifIfd.data, isEmpty);
  });

  test('a 12 MP photo comes out ≤ 1280 px on the longest edge, aspect kept',
      () {
    final out = normalizeImage(_gpsTaggedPhoto(width: 4000, height: 3000));

    final decoded = img.decodeJpg(out)!;
    expect(decoded.width, kMaxImageEdge);
    expect(decoded.height, (kMaxImageEdge * 3000 / 4000).round());
  });

  test('portrait orientation resizes on height', () {
    final out = normalizeImage(_gpsTaggedPhoto(width: 3000, height: 4000));

    final decoded = img.decodeJpg(out)!;
    expect(decoded.height, kMaxImageEdge);
    expect(decoded.width, (kMaxImageEdge * 3000 / 4000).round());
  });

  test('small images are not upscaled', () {
    final out = normalizeImage(_gpsTaggedPhoto(width: 640, height: 480));

    final decoded = img.decodeJpg(out)!;
    expect(decoded.width, 640);
    expect(decoded.height, 480);
  });

  test('normalized output is materially smaller than the source', () {
    final source = _gpsTaggedPhoto();
    final out = normalizeImage(source);
    expect(out.length, lessThan(source.length));
  });

  test('garbage bytes fail loudly, not silently', () {
    expect(
      () => normalizeImage(Uint8List.fromList([1, 2, 3, 4])),
      throwsFormatException,
    );
  });

  // --- BUG-015: the hero is bounded by design, not by luck -----------------
  //
  // `registerDog` inlines the hero as base64 into the dog document, in the same
  // atomic batch as the dog itself, and firestore.rules caps that string at
  // 900,000 characters. The full normalized photo used to go in there, so its
  // size was decided entirely by photo content: measured real photographs land
  // at 236,000-492,000 characters, i.e. ~2x headroom held by luck. These tests
  // pin the bound rather than the scare — an earlier version asserted that a
  // detailed photo blew the limit outright, which was true only of a synthetic
  // fixture harsher than any camera and is retracted (see bugs.md).

  /// Spatially-correlated detail plus fine grain — real photo statistics, not
  /// i.i.d. noise (the same distinction that let BUG-004 hide behind a green
  /// suite). `blockPx` sets how busy the frame is; 4 px is harsher than any
  /// real photograph.
  Uint8List detailed(int w, int h, {required int blockPx}) {
    final rnd = Random(7);
    final image = img.Image(width: w, height: h);
    final cols = w ~/ blockPx + 1;
    final coarse = [
      for (var i = 0; i < cols * (h ~/ blockPx + 1) * 3; i++) rnd.nextInt(256),
    ];
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final bi = ((y ~/ blockPx) * cols + (x ~/ blockPx)) * 3;
        image.setPixelRgb(
          x,
          y,
          (coarse[bi] + rnd.nextInt(60) - 30).clamp(0, 255),
          (coarse[bi + 1] + rnd.nextInt(60) - 30).clamp(0, 255),
          (coarse[bi + 2] + rnd.nextInt(60) - 30).clamp(0, 255),
        );
      }
    }
    return Uint8List.fromList(img.encodeJpg(image, quality: 95));
  }

  test('the unbounded hero is content-dependent — which is the actual problem',
      () {
    // Not "it always overflows" (it does not, on real photos) but "its size is
    // whatever the photograph decides". A 16x spread between a smooth frame and
    // a busy one, on a field with a hard cap and no guard, is the finding that
    // survived measurement.
    final smooth = base64Encode(normalizeImage(detailed(1600, 1200, blockPx: 64)));
    final busy = base64Encode(normalizeImage(detailed(1600, 1200, blockPx: 4)));

    expect(busy.length, greaterThan(smooth.length * 2));
    // And the busy synthetic case genuinely does exceed the cap — which is why
    // the ladder below exists, even though no real photo has reached it.
    expect(busy.length, greaterThan(900000));
  });

  test('the hero thumbnail stays under the cap on every detail level', () {
    for (final blockPx in [64, 16, 4, 2]) {
      final normalized = normalizeImage(detailed(1600, 1200, blockPx: blockPx));
      final hero = makeThumbnail(normalized);

      expect(hero, isNotNull,
          reason: 'blockPx=$blockPx should still yield a hero');
      expect(base64Encode(hero!).length, lessThan(900000),
          reason: 'blockPx=$blockPx must fit firestore.rules’ cap');
      expect(hero.lengthInBytes, lessThanOrEqualTo(kMaxHeroBytes));
    }
  });

  test('the map thumbnail fits a pin: ≤ 96 px and ≤ 9000 bytes', () {
    for (final blockPx in [64, 16, 4]) {
      final thumb =
          makeMapThumb(normalizeImage(detailed(1600, 1200, blockPx: blockPx)));
      expect(thumb, isNotNull, reason: 'blockPx=$blockPx');
      final decoded = img.decodeJpg(thumb!)!;
      expect(decoded.width, kMapThumbEdge);
      expect(decoded.height, lessThanOrEqualTo(kMapThumbEdge));
      expect(thumb.lengthInBytes, lessThanOrEqualTo(kMaxMapThumbBytes));
      // firestore.rules caps mapPins.thumb at 12000 characters of base64.
      expect(base64Encode(thumb).length, lessThanOrEqualTo(12000));
    }
    expect(makeMapThumb(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('the thumbnail is bounded in pixels and keeps its aspect ratio', () {
    final hero = makeThumbnail(normalizeImage(_gpsTaggedPhoto()))!;

    final decoded = img.decodeJpg(hero)!;
    expect(decoded.width, kThumbnailEdge);
    expect(decoded.height, (kThumbnailEdge * 3000 / 4000).round());
  });

  test('the thumbnail carries no EXIF either — it is publicly readable', () {
    final hero = makeThumbnail(normalizeImage(_gpsTaggedPhoto()))!;

    final decoded = img.decodeJpg(hero)!;
    expect(decoded.exif.gpsIfd.data, isEmpty);
    expect(decoded.exif.imageIfd.data, isEmpty);
  });

  test('an image already smaller than the thumbnail edge is not upscaled', () {
    final hero = makeThumbnail(
      normalizeImage(_gpsTaggedPhoto(width: 320, height: 240)),
    )!;

    final decoded = img.decodeJpg(hero)!;
    expect(decoded.width, 320);
    expect(decoded.height, 240);
  });
}
