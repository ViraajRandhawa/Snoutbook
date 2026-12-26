import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_pencil.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/camera_zoom.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';

import '../../fakes/bad_names.dart';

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
  testWidgets('a zoom pill is said once', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Material(
        child: ZoomPills(
            zoom: CameraZoom(wide: (min: 1, max: 16)), onSelect: (_) {}),
      ),
    ));
    expect(badNames(tester), isEmpty);
    expect(find.bySemanticsLabel(RegExp(r'^Zoom [^\n]+$')), findsWidgets);
    semantics.dispose();
  });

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

  test('the brackets are four corners of 22 pt arms and a 12 pt cross', () {
    const size = Size(346, 634);
    final box = FramePainter.boxIn(size);
    final marks = FramePainter.marksIn(size);
    expect(marks, hasLength(6));
    expect(marks[0][1], box.topLeft);
    expect(marks[3][1], box.bottomRight);
    expect((marks[0][2] - marks[0][1]).distance, 22);
    expect((marks[4][1] - marks[4][0]).distance, 12);
  });

  test('the chip sits on the brackets\' top edge, never up in the stamp', () {
    const tall = Size(346, 634);
    expect(LiveDogChip.topIn(tall) + LiveDogChip.labelSize.height / 2, closeTo(FramePainter.boxIn(tall).top, 0.01));
    // A short viewfinder: the box's top edge is near the stamp, so the chip
    // stays just under it.
    expect(LiveDogChip.topIn(const Size(320, 240)), 44);
  });

  // Big phone and small phone, as large as the viewfinder is on them.
  for (final (size, scale, shown) in [
    (const Size(346, 634), 1.0, true),
    (const Size(280, 480), 1.0, true),
    (const Size(280, 480), 2.0, false),
    (const Size(280, 480), 3.1, false),
    (const Size(346, 634), 3.1, false),
  ]) {
    testWidgets('the stamp at ${size.width.round()} wide, text x$scale: '
        '${shown ? 'there, clear of the chip and the flash' : 'left out'} '
        '(sb52)', (tester) async {
      await _pump(
        tester,
        SizedBox.fromSize(
          size: size,
          child: EntryStampCorner(date: DateTime(2026, 12, 26), chip: true),
        ),
        textScale: scale,
      );
      final stamp = find.byType(EntryStamp);
      expect(stamp, shown ? findsOneWidget : findsNothing);
      if (!shown) return;
      final corner = tester.getTopLeft(find.byType(EntryStampCorner));
      final r = tester.getRect(stamp).shift(-corner);
      expect(r.topLeft, const Offset(12, 12));
      expect(r.right, lessThanOrEqualTo(size.width - 52));
      expect(r.bottom, lessThanOrEqualTo(LiveDogChip.topIn(size)));
    });
  }

  test('a dashed outline keeps every other piece', () {
    final line = Path()..moveTo(0, 0)..lineTo(100, 0);
    final pieces = dashed(line, 5).computeMetrics().toList();
    expect(pieces, hasLength(10));
    expect(pieces.first.length, closeTo(5, 0.01));
  });

  for (final (name, mode) in _modes) {
    testWidgets('$name: the live chip is pencil only, no fill', (tester) async {
      await _pump(tester, const LiveDogChip(dogInFrame: true), mode: mode);
      expect(find.text('DOG IN FRAME'), findsOneWidget);
      expect(find.bySemanticsLabel('Dog in frame'), findsOneWidget);
      expect(find.byType(CamPencil), findsOneWidget);
      // Transparent (Vortex): nothing in the chip paints a background.
      expect(
        find.descendant(of: find.byType(LiveDogChip), matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      final text = tester.widget<Text>(find.text('DOG IN FRAME'));
      expect(text.style?.shadows, isNotEmpty, reason: 'readable over any photo');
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

    testWidgets('$name: photos are taped on the page, KEY under the first, one dashed slot after', (tester) async {
      final shots = [
        CameraShot(bytes: _png, source: ShotSource.camera),
        CameraShot(bytes: _png, source: ShotSource.library),
      ];
      final tapped = <int>[];
      var added = 0;
      await _pump(
        tester,
        Filmstrip(
          shots: shots,
          onTap: tapped.add,
          // As if both flew in from the preview: no rise-in animation.
          flown: <CameraShot, GlobalKey>{for (final s in shots) s: GlobalKey()},
          onAdd: () => added++,
        ),
        mode: mode,
      );
      expect(find.text('KEY'), findsOneWidget);
      expect(find.bySemanticsLabel('Key photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 2'), findsOneWidget);
      expect(find.bySemanticsLabel(CameraWords.addPhoto), findsOneWidget);
      // The empty slot is the app's dashed pencil tile with a drawn plus.
      final slot = find.byWidgetPredicate(
        (w) => w is PencilBorder && w.seed == 'cam-add-tile' && w.dash != null,
      );
      expect(slot, findsOneWidget);
      expect(
        find.descendant(
          of: slot,
          matching: find.byWidgetPredicate(
            (w) => w is PencilGlyphIcon && w.glyph == PencilGlyph.plus,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.bySemanticsLabel('Photo 2'));
      expect(tapped, [1]);
      await tester.tap(find.bySemanticsLabel(CameraWords.addPhoto));
      expect(added, 1);
    });
  }

  testWidgets('the album tile keeps its small dark pill', (tester) async {
    await _pump(tester, const LiveDogChip(dogInFrame: true, compact: true));
    expect(find.text('Dog'), findsOneWidget);
    expect(find.byType(CamPencil), findsNothing);
  });

  for (final reduced in [false, true]) {
    testWidgets('a new photo ${reduced ? 'fades in where it stays under Reduce Motion' : 'rises into the strip'}',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: app!,
        ),
        home: Scaffold(
          body: Filmstrip(
            shots: [CameraShot(bytes: _png, source: ShotSource.camera)],
            onTap: (_) {},
          ),
        ),
      ));
      final photo = find.byType(Image).first;
      await tester.pump(const Duration(milliseconds: 40));
      final onTheWay = tester.getRect(photo);
      await tester.pumpAndSettle();
      expect(tester.getRect(photo) == onTheWay, reduced);
    });
  }

  testWidgets('a full strip has no empty slot', (tester) async {
    final shots = [
      for (var i = 0; i < kMaxDogPhotos; i++) CameraShot(bytes: _png, source: ShotSource.camera),
    ];
    await _pump(
      tester,
      Filmstrip(
        shots: shots,
        onTap: (_) {},
        flown: <CameraShot, GlobalKey>{for (final s in shots) s: GlobalKey()},
      ),
    );
    expect(find.bySemanticsLabel(CameraWords.addPhoto), findsNothing);
  });

  for (final (name, mode) in _modes) {
    testWidgets('$name: the stamp and the camera controls draw in pencil', (tester) async {
      await _pump(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            EntryStamp(date: DateTime(2026, 12, 6)),
            GalleryThumb(thumb: null, onTap: () {}),
            Shutter(enabled: true, onPressed: () {}),
          ],
        ),
        mode: mode,
      );
      expect(find.text('NEW ENTRY · 6 DEC 2026'), findsOneWidget);
      expect(find.byType(CamPencil), findsNWidgets(3));
      expect(tester.getSize(find.byType(Shutter)), const Size(72, 72));
      expect(tester.takeException(), isNull);
    });
  }
}
