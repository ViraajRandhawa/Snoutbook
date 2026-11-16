import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/key_photo_framer.dart';

void main() {
  testWidgets('dragging the photo moves the frame across it', (tester) async {
    final bytes = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 400, height: 200)));
    final initial = KeyFrame.around(400, 200);
    KeyFrame? last;
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Center(
          child: KeyPhotoFramer(
              bytes: bytes, initial: initial, onChanged: (f) => last = f),
        ),
      ),
    ));

    // A 2:1 photo in a 4:3 frame: full height, two thirds of the width.
    expect(initial.w, closeTo(2 / 3, 1e-9));
    await tester.drag(find.byType(InteractiveViewer), const Offset(-100, 0));
    await tester.pumpAndSettle();

    expect(last, isNotNull);
    expect(last!.x, greaterThan(initial.x + 0.05));
    expect(last!.y, 0);
    expect(last!.w, closeTo(initial.w, 1e-6));
    expect(last!.x + last!.w, lessThanOrEqualTo(1 + 1e-9));
  });
}
