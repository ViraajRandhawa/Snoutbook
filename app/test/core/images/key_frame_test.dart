import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/images/key_frame.dart';

Uint8List _jpeg(int w, int h) =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: w, height: h)));

void main() {
  test('the frame is 4:3 on a landscape photo, 3:4 on a portrait one', () {
    // 16:9 landscape: full height, 3/4 of the width, centred.
    expect(KeyFrame.around(1280, 720),
        const KeyFrame(x: 0.125, y: 0, w: 0.75, h: 1));
    // 9:16 portrait: full width; a 3:4 frame is 3/4 of its height.
    final p = KeyFrame.around(720, 1280);
    expect(p.w, 1);
    expect(p.h, closeTo(720 * 4 / 3 / 1280, 1e-9));
    // A 4:3 photo is its own frame.
    expect(KeyFrame.around(1280, 960),
        const KeyFrame(x: 0, y: 0, w: 1, h: 1));
  });

  test('the frame follows the focus but never leaves the photo', () {
    final f = KeyFrame.around(1280, 720, focusX: 0.95, zoom: 2);
    expect(f.w, 0.375);
    expect(f.x + f.w, 1);
    expect(f.y, closeTo(0.25, 1e-9));
  });

  test('crop and focus maps round to 4 places', () {
    const f = KeyFrame(x: 0.123456, y: 0, w: 0.5, h: 0.5);
    expect(f.toCrop(), {'x': 0.1235, 'y': 0.0, 'w': 0.5, 'h': 0.5});
    expect(f.toFocus(), {'x': 0.3735, 'y': 0.25});
  });

  test('a malformed stored crop reads as no frame', () {
    expect(KeyFrame.fromCrop({'x': 0, 'y': 0, 'w': 1, 'h': 1}),
        const KeyFrame(x: 0, y: 0, w: 1, h: 1));
    expect(KeyFrame.fromCrop({'x': 0, 'y': 0, 'w': 1.5, 'h': 1}), isNull);
    expect(KeyFrame.fromCrop({'x': 0, 'y': 0, 'w': 0, 'h': 1}), isNull);
    expect(KeyFrame.fromCrop({'x': '0', 'y': 0, 'w': 1, 'h': 1}), isNull);
    expect(KeyFrame.fromCrop('nope'), isNull);
  });

  test('jpegSize reads the header without decoding', () {
    expect(jpegSize(_jpeg(40, 30)), (width: 40, height: 30));
    expect(jpegSize(_jpeg(30, 40)), (width: 30, height: 40));
    expect(jpegSize(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
  });

  test('the hero thumbnail is cut from the frame', () {
    final hero = makeThumbnail(_jpeg(400, 300),
        frame: const KeyFrame(x: 0.5, y: 0, w: 0.5, h: 0.5))!;
    expect(jpegSize(hero), (width: 200, height: 150));
  });
}
