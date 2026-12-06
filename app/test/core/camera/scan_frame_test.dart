import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';

// A 1x1 PNG, so prints decode like real photos.
final _png = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

const _modes = <(String, ThemeMode)>[
  ('light', ThemeMode.light),
  ('dark', ThemeMode.dark),
];

/// Pumps [child] on the notebook page; overflow fails the test.
Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: mode,
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: NotebookPaper(child: app!),
    ),
    home: Scaffold(body: Center(child: child)),
  ));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  test('the stamp is round 7\'s: NEW ENTRY and the date in caps', () {
    expect(newEntryStamp(DateTime(2026, 12, 6)), 'NEW ENTRY · 6 DEC 2026');
    expect(newEntryStamp(DateTime(2027, 1, 31)), 'NEW ENTRY · 31 JAN 2027');
  });

  test('the brackets sit round 7\'s box: 84% wide, 56% tall, centred at 42%', () {
    final box = FramePainter.boxIn(const Size(346, 634));
    expect(box.center.dx, closeTo(173, 0.01));
    expect(box.center.dy, closeTo(634 * 0.42, 0.01));
    expect(box.width, closeTo(346 * 0.84, 0.01));
    expect(box.height, closeTo(634 * 0.56, 0.01));
  });

  for (final (name, mode) in _modes) {
    testWidgets('$name: the live chip is a pencilled notebook label', (tester) async {
      await _pump(tester, const LiveDogChip(dogInFrame: true), mode: mode);
      expect(find.text('DOG IN FRAME'), findsOneWidget);
      expect(find.bySemanticsLabel('Dog in frame'), findsOneWidget);
      expect(find.byType(PencilBorder), findsOneWidget);
      final size = tester.getSize(find.byType(LiveDogChip));
      expect(size.width, LiveDogChip.labelSize.width);
      expect(size.height, LiveDogChip.labelSize.height);

      await _pump(tester, const LiveDogChip(dogInFrame: false), mode: mode);
      expect(find.text('NO DOG YET'), findsOneWidget);
      // Same outline for both phrases: the label does not change width.
      expect(tester.getSize(find.byType(LiveDogChip)).width, LiveDogChip.labelSize.width);
    });

    testWidgets('$name: the chip grows for large text instead of overflowing', (tester) async {
      await _pump(tester, const LiveDogChip(dogInFrame: true), mode: mode, textScale: 2.0);
      expect(find.text('DOG IN FRAME'), findsOneWidget);
      expect(tester.getSize(find.byType(LiveDogChip)).width, greaterThan(LiveDogChip.labelSize.width));
    });

    testWidgets('$name: photos are taped on the page, KEY under the first, empty slots after', (tester) async {
      final shots = [
        CameraShot(bytes: _png, source: ShotSource.camera),
        CameraShot(bytes: _png, source: ShotSource.library),
      ];
      final tapped = <int>[];
      await _pump(
        tester,
        Filmstrip(
          shots: shots,
          onTap: tapped.add,
          // As if both flew in from the preview: no rise-in animation.
          flown: <CameraShot, GlobalKey>{for (final s in shots) s: GlobalKey()},
        ),
        mode: mode,
      );
      expect(find.text('KEY'), findsOneWidget);
      expect(find.bySemanticsLabel('Key photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 2'), findsOneWidget);
      expect(find.byType(PencilBorder), findsNWidgets(kMaxDogPhotos - shots.length));
      await tester.tap(find.bySemanticsLabel('Photo 2'));
      expect(tapped, [1]);
    });
  }

  testWidgets('the album tile keeps its small dark pill', (tester) async {
    await _pump(tester, const LiveDogChip(dogInFrame: true, compact: true));
    expect(find.text('Dog'), findsOneWidget);
    expect(find.byType(PencilBorder), findsNothing);
  });
}
