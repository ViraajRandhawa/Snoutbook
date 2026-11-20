import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/map/presentation/pin_images.dart';

const _colors = (
  ring: Color(0xFF1B2333),
  paper: Color(0xFFEDF0E4),
  mount: Color(0xFFF7F8F2),
  ink: Color(0xFF1B2333),
);

void main() {
  testWidgets('a pin is drawn at the screen’s pixel ratio', (tester) async {
    await tester.runAsync(() async {
      final png = await renderPhotoPin(
        thumbBase64: null,
        name: 'Moti',
        colors: _colors,
        ringWidth: 2,
        pixelRatio: 2,
      );
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect(image.width, (kPinWidth * 2).ceil());
      expect(image.height, (kPinHeight * 2).ceil());
    });
  });

  testWidgets('a photo, no photo and a junk photo all give a pin',
      (tester) async {
    await tester.runAsync(() async {
      Future<List<int>> pin(String? thumb) => renderPhotoPin(
            thumbBase64: thumb,
            name: 'Moti',
            colors: _colors,
            ringWidth: 2,
            pixelRatio: 1,
          );
      final letter = await pin(null);
      final photo = await pin(base64Encode(letter)); // any real image
      final junk = await pin('bm90IGFuIGltYWdl');
      expect(letter, isNotEmpty);
      expect(photo, isNot(equals(letter)));
      expect(junk, equals(letter));
    });
  });

  testWidgets('a paw stamp for the walk is drawn at the screen’s pixel ratio',
      (tester) async {
    await tester.runAsync(() async {
      final png = await renderPawStamp(
          color: const Color(0xFF1B2333), pixelRatio: 3);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect(image.width, (kPawSize * 3).ceil());
      expect(image.height, (kPawSize * 3).ceil());
    });
  });
}
