import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_session.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/dog_library.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/register/presentation/add_dog_photos_page.dart';

/// The photo screens on a small phone at 200 % text (sb47): with the camera
/// refused, the way on is a button that must stay on the screen.

final _png = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

CameraShot _shot() => CameraShot(
    bytes: Uint8List.fromList(_png), source: ShotSource.library);

Future<void> _show(WidgetTester tester, Widget home) async {
  CameraLock.reset();
  tester.view
    ..physicalSize = const Size(320, 568)
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dogLibraryProvider.overrideWithValue(FakeDogLibrary()),
    ],
    child: MaterialApp(theme: buildLightTheme(), home: home),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _reach(WidgetTester tester, String words) async {
  final finder = find.text(words);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  final box = tester.getRect(finder);
  expect(box.top, greaterThanOrEqualTo(0), reason: words);
  expect(box.bottom, lessThanOrEqualTo(568), reason: words);
  expect(finder.hitTestable(), findsOneWidget, reason: words);
}

/// The newest photo is painted over the bottom of the viewfinder: no button
/// may lie under it, also before a scroll.
void _clearOfThumb(WidgetTester tester, String words) {
  final thumb = find.byType(GalleryThumb);
  if (thumb.evaluate().isEmpty) return;
  final button = find.ancestor(
      of: find.text(words), matching: find.bySubtype<ButtonStyleButton>());
  expect(tester.getRect(button).overlaps(tester.getRect(thumb)), isFalse,
      reason: '$words lies under the newest photo');
}

/// [words] are on one line, whole, and touch none of [others].
void _whole(WidgetTester tester, String words, List<String> others) {
  final box = tester.getRect(find.text(words));
  final text = tester.renderObject<RenderParagraph>(find.descendant(
      of: find.text(words), matching: find.byType(RichText)));
  expect(text.didExceedMaxLines, isFalse, reason: words);
  expect(
      text.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: words.length)),
      hasLength(1),
      reason: '$words is on one line');
  expect(box.left, greaterThanOrEqualTo(0), reason: words);
  expect(box.right, lessThanOrEqualTo(320), reason: words);
  for (final other in others) {
    expect(box.overlaps(tester.getRect(find.text(other))), isFalse,
        reason: '$words and $other');
  }
}

void main() {
  void camera(String code) {
    const channel = MethodChannel('plugins.flutter.io/camera');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: code));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  for (final mode in CameraMode.values) {
    testWidgets('${mode.name}: camera refused, the way to Settings and to the '
        'photos can be reached', (tester) async {
      camera('CameraAccessDenied');
      await _show(tester, SnoutCamera(mode: mode, initial: [_shot()]));
      expect(tester.takeException(), isNull);
      _clearOfThumb(tester, CameraWords.openSettings);
      _clearOfThumb(tester, CameraWords.choosePhoto);
      await _reach(tester, CameraWords.openSettings);
      await _reach(tester, CameraWords.choosePhoto);
      _clearOfThumb(tester, CameraWords.choosePhoto);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('${mode.name}: a camera that would not start',
        (tester) async {
      camera('CameraInUse');
      await _show(tester, SnoutCamera(mode: mode, initial: [_shot()]));
      expect(tester.takeException(), isNull);
      _clearOfThumb(tester, CameraWords.choosePhoto);
      await _reach(tester, 'Try again');
      await _reach(tester, CameraWords.choosePhoto);
      _clearOfThumb(tester, CameraWords.choosePhoto);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('Add dog camera: the bar’s words are whole and apart',
      (tester) async {
    camera('CameraInUse');
    await _show(tester,
        SnoutCamera(mode: CameraMode.add, initial: [_shot(), _shot()]));
    expect(tester.takeException(), isNull);
    _whole(tester, CameraWords.cancel, [CameraWords.newDog]);
    _whole(tester, CameraWords.next, [CameraWords.newDog]);
    _whole(tester, CameraWords.newDog, []);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Add dog’s photo page: Next and both ways to add can be reached',
      (tester) async {
    camera('CameraAccessDenied');
    await _show(
      tester,
      AddDogPhotosPage(
          initial: [_shot()],
          onNext: (_) {},
          onCancel: () {},
          onChanged: (_) {}),
    );
    expect(tester.takeException(), isNull);
    _whole(tester, AddDogPhotosWords.cancel, [AddDogPhotosWords.title]);
    _whole(tester, AddDogPhotosWords.title, []);
    expect(tester.getSize(find.byKey(const Key('add-dog-take-photo'))).height,
        tester.getSize(find.byKey(const Key('add-dog-library'))).height,
        reason: 'the two cards are as high as each other');
    for (final box in tester.renderObjectList<RenderParagraph>(find.descendant(
        of: find.text(AddDogPhotosWords.optional),
        matching: find.byType(RichText)))) {
      expect(
          box.getBoxesForSelection(const TextSelection(
              baseOffset: 0, extentOffset: AddDogPhotosWords.optional.length)),
          hasLength(1),
          reason: 'Optional is on one line');
    }
    for (final words in [
      AddDogPhotosWords.takePhoto,
      AddDogPhotosWords.library,
    ]) {
      await tester.ensureVisible(find.text(words));
      expect(
          tester
              .renderObject<RenderParagraph>(find.descendant(
                  of: find.text(words), matching: find.byType(RichText)))
              .didExceedMaxLines,
          isFalse,
          reason: words);
    }
    for (final key in ['add-dog-library', 'add-dog-next']) {
      final button = find.byKey(Key(key));
      await tester.ensureVisible(button);
      await tester.pump(const Duration(milliseconds: 300));
      expect(button.hitTestable(), findsOneWidget, reason: key);
      expect(tester.getRect(button).bottom, lessThanOrEqualTo(568),
          reason: key);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
