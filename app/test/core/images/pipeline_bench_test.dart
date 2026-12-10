// sb33 measurement: how long the pure-Dart image steps take on photos the size
// a phone hands over. Prints timings; asserts nothing about speed.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';

/// A photo-like JPEG: smooth shading plus sensor-like noise, so it costs
/// about what a camera JPEG costs to decode (pure noise or flat colour don't).
Uint8List photoLike(int w, int h, int quality) {
  final r = Random(7);
  final image = img.Image(width: w, height: h);
  for (final p in image) {
    final x = p.x / w, y = p.y / h;
    int c(double v) => (v * 255 + r.nextInt(25) - 12).clamp(0, 255).toInt();
    p
      ..r = c(0.5 + 0.4 * sin(6 * x + 3 * y))
      ..g = c(0.5 + 0.4 * sin(5 * y - 2 * x))
      ..b = c(0.5 + 0.3 * cos(4 * x * y + x));
  }
  return img.encodeJpg(image, quality: quality);
}

int ms(void Function() f) {
  final s = Stopwatch()..start();
  f();
  return s.elapsedMilliseconds;
}

void main() {
  test('[BENCH-sb33] image pipeline timings', () {
    const sizes = [
      (1280, 720, 'camera preset high'),
      (1280, 960, 'picker downscaled to 1280'),
      (2048, 1536, 'album page / picker downscaled to 2048'),
      (4032, 3024, '12 MP'),
      (5712, 4284, '24 MP'),
      (8064, 6048, '48 MP'),
    ];
    for (final (w, h, what) in sizes) {
      final raw = photoLike(w, h, 95);
      late Uint8List normalized;
      final decode = [for (var i = 0; i < 2; i++) ms(() => img.decodeImage(raw))].reduce(min);
      final norm = [for (var i = 0; i < 2; i++) ms(() => normalized = normalizeImage(raw))].reduce(min);
      final fit = ms(() => fitForInline(normalized));
      final thumb = ms(() => makeThumbnail(normalized));
      // ignore: avoid_print
      print('[BENCH-sb33] ${w}x$h ($what): raw ${raw.length ~/ 1024} KB, '
          'decode $decode ms, normalizeImage $norm ms -> ${normalized.length ~/ 1024} KB, '
          'fitForInline $fit ms, makeThumbnail $thumb ms');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
