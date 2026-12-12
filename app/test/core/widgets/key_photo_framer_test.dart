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
    await tester.drag(find.byType(KeyPhotoFramer), const Offset(-100, 0));
    await tester.pumpAndSettle();

    expect(last, isNotNull);
    expect(last!.x, greaterThan(initial.x + 0.05));
    expect(last!.y, 0);
    expect(last!.w, closeTo(initial.w, 1e-6));
    expect(last!.x + last!.w, lessThanOrEqualTo(1 + 1e-9));
  });

  testWidgets('a portrait photo gets a portrait window, the rest dimmed',
      (tester) async {
    final bytes = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 300, height: 600)));
    final initial = KeyFrame.around(300, 600);
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Center(
          child: KeyPhotoFramer(
              bytes: bytes, initial: initial, onChanged: (_) {}),
        ),
      ),
    ));

    // A 1:2 photo in a 3:4 frame: full width, two thirds of the height.
    expect(initial.w, closeTo(1, 1e-9));
    expect(initial.h, closeTo(2 / 3, 1e-9));
    // The photo is drawn past the window: taller than the window itself.
    final photo = tester.getSize(find.byType(Image));
    final stage = tester.getSize(find.byType(KeyPhotoFramer));
    expect(photo.height, greaterThan(stage.height - 2 * KeyPhotoFramer.endMargin));
  });

  testWidgets('pinching in zooms the frame, and it never leaves the photo',
      (tester) async {
    final bytes = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 400, height: 300)));
    KeyFrame? last;
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Center(
          child: KeyPhotoFramer(
              bytes: bytes,
              initial: KeyFrame.around(400, 300),
              onChanged: (f) => last = f),
        ),
      ),
    ));
    final centre = tester.getCenter(find.byType(KeyPhotoFramer));
    final a = await tester.startGesture(centre - const Offset(20, 0),
        pointer: 11);
    final b = await tester.startGesture(centre + const Offset(20, 0),
        pointer: 12);
    await tester.pump();
    await a.moveBy(const Offset(-60, 0));
    await b.moveBy(const Offset(60, 0));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pumpAndSettle();

    expect(last, isNotNull);
    expect(last!.w, lessThan(0.6));
    // Still 4:3 in pixels, which on a 4:3 photo is the same fraction each way.
    expect(last!.h / last!.w, closeTo(1, 1e-6));
    expect(last!.x + last!.w, lessThanOrEqualTo(1 + 1e-9));
    expect(last!.y + last!.h, lessThanOrEqualTo(1 + 1e-9));
  });

  testWidgets('in its sheet, a drag on the photo moves the photo, not the sheet',
      (tester) async {
    final bytes = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 300, height: 600)));
    // A 1:2 photo in a 3:4 frame leaves a third of its height to move in.
    final initial = KeyFrame.around(300, 600);
    KeyFrame? result;
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showKeyPhotoFramer(context,
                bytes: bytes,
                initial: KeyFrame(x: 0, y: 0, w: initial.w, h: initial.h),
                fallback: initial),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Pull the photo up: the frame slides down it and the sheet stays open.
    await tester.drag(find.byType(KeyPhotoFramer), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(find.text('Frame the photo'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.y, greaterThan(0));
  });
}
