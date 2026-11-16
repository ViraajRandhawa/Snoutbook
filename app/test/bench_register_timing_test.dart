// TEMPORARY (2026-11-16): times the register path's image work on the CI
// runner so the slowness report has numbers. Removed in the next commit.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';

void main() {
  test('BENCH register image path', () {
    final rnd = Random(1);
    // A 12 MP phone-sized frame: smooth gradient plus fur-like noise.
    final src = img.Image(width: 4032, height: 3024);
    for (final p in src) {
      final n = rnd.nextInt(40);
      p
        ..r = (p.x * 255 ~/ 4032 + n).clamp(0, 255)
        ..g = (p.y * 255 ~/ 3024 + n).clamp(0, 255)
        ..b = (128 + n).clamp(0, 255);
    }
    final camera = img.encodeJpg(src, quality: 90);
    final sw = Stopwatch()..start();
    final norm = normalizeImage(camera);
    final tNorm = sw.elapsedMilliseconds;
    sw.reset();
    final fit = fitForInline(norm)!;
    final tFit = sw.elapsedMilliseconds;
    sw.reset();
    final thumb = makeThumbnail(norm);
    final tThumb = sw.elapsedMilliseconds;
    final b64 = base64Encode(fit).length;
    // ignore: avoid_print
    print('BENCH camera=${camera.length}B normalize=${tNorm}ms '
        'normalized=${norm.length}B fitForInline=${tFit}ms inlineB64=${b64}chars '
        'thumbnail=${tThumb}ms thumb=${thumb?.length}B '
        'x5 batch≈${(b64 * 5 / 1e6).toStringAsFixed(2)}MB');
  });
}
