import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/dog_crop.dart';
import 'package:pawid/core/images/dog_vision.dart';

Uint8List _jpeg(int width, int height) =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: width, height: height)));

void main() {
  test('crops a padded square around the dog and re-expresses its box', () {
    final up = cropForScan((
      jpeg: _jpeg(400, 300),
      box: const DogBox(x: 0.25, y: 0.25, w: 0.5, h: 0.5, confidence: 0.8),
    ))!;
    final crop = img.decodeJpg(up.jpeg)!;
    // Box 200x150 px, padded 25% → 300x225, squared → 300 (the frame's height).
    expect(crop.width, 300);
    expect(crop.height, 300);

    final d = jsonDecode(up.clientDetection) as Map<String, Object?>;
    expect(d['source'], 'apple-vision');
    expect(d['confidence'], 0.8);
    expect(d['frameArea'], closeTo(0.25, 1e-9));
    final bbox = (d['bbox']! as List<Object?>).cast<num>();
    expect(bbox[0], closeTo(50 / 300, 1e-9)); // left edge moved 50 px
    expect(bbox[1], closeTo(75 / 300, 1e-9));
    expect(bbox[2], closeTo(200 / 300, 1e-9));
    expect(bbox[3], closeTo(150 / 300, 1e-9));
  });

  test('a dog at the edge keeps the crop inside the frame', () {
    final up = cropForScan((
      jpeg: _jpeg(400, 400),
      box: const DogBox(x: 0.8, y: 0, w: 0.2, h: 0.2, confidence: 0.9),
    ))!;
    final d = jsonDecode(up.clientDetection) as Map<String, Object?>;
    final bbox = (d['bbox']! as List<Object?>).cast<num>();
    // 80 px box + 25% pad = 120 px square, pushed back to x 280..400, y 0..120.
    expect(img.decodeJpg(up.jpeg)!.width, 120);
    expect(bbox[0], closeTo(40 / 120, 1e-9));
    expect(bbox[1], 0);
    expect(bbox[0] + bbox[2], lessThanOrEqualTo(1));
  });

  test('undecodable bytes give null (the caller sends the whole photo)', () {
    expect(
      cropForScan((
        jpeg: Uint8List.fromList([1, 2, 3]),
        box: const DogBox(x: 0, y: 0, w: 1, h: 1, confidence: 1),
      )),
      isNull,
    );
  });
}
