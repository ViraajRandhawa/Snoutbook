import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/dog_camera_page.dart';
import 'package:pawid/core/camera/dog_library.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/register/presentation/add_dog_photos_page.dart';
import 'package:pawid/features/register/presentation/register_screen.dart';

import '../../fakes/bad_names.dart';
import '../../fakes/small_phone.dart';

final _png = Uint8List.fromList(base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
));

CameraShot _shot({ShotSource source = ShotSource.library}) =>
    CameraShot(bytes: _png, source: source);

/// A photo unlike the others: bytes after the PNG's end don't change it.
CameraShot _photo(int n) =>
    CameraShot(bytes: Uint8List.fromList([..._png, n]), source: ShotSource.library);

class _RecordingLibrary extends FakeDogLibrary {
  _RecordingLibrary({super.picked});

  final limits = <int>[];

  @override
  Stream<CameraShot> pick(int limit) {
    limits.add(limit);
    return super.pick(limit);
  }
}

/// Photos are turned off for Snoutbook.
class _DeniedLibrary extends FakeDogLibrary {
  @override
  Stream<CameraShot> pick(int limit) =>
      Stream.error(PlatformException(code: 'photo_access_denied'));
}

class _Harness {
  List<CameraShot>? next;
  final changes = <List<CameraShot>>[];
  var cancelled = 0;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  required DogLibrary library,
  List<CameraShot> initial = const [],
}) async {
  tester.view
    ..physicalSize = const Size(390 * 3, 844 * 3)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final h = _Harness();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dogLibraryProvider.overrideWithValue(library)],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: AddDogPhotosPage(
          initial: initial,
          onNext: (shots) => h.next = shots,
          onCancel: () => h.cancelled++,
          onChanged: h.changes.add,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return h;
}

bool _nextDimmed(WidgetTester tester) =>
    tester
        .widget<Opacity>(find
            .ancestor(
                of: find.byKey(const Key('add-dog-next')),
                matching: find.byType(Opacity))
            .first)
        .opacity <
    1;

void main() {
  testWidgets('largest text on a small phone: both choices are whole (sb52)',
      (tester) async {
    await _pump(tester, library: _RecordingLibrary());
    smallPhoneLargestText(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectWhole(tester, AddDogPhotosWords.takePhoto);
    expectWhole(tester, AddDogPhotosWords.library);
  });

  testWidgets('every photo and button has a name of its own', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester,
        library: _RecordingLibrary(), initial: [_photo(1), _photo(2), _photo(3)]);
    expect(badNames(tester), isEmpty);
    // What a tap does is a hint, not part of the name.
    expect(find.bySemanticsLabel('Key photo'), findsOneWidget);
    expect(find.bySemanticsLabel('Photo 2'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('Next is dimmed with 1 photo and not with 2; no step label',
      (tester) async {
    final a = _photo(1), b = _photo(2);
    final lib = _RecordingLibrary(picked: [b]);
    final h = await _pump(tester, library: lib, initial: [a]);

    expect(find.text('Add dog'), findsOneWidget);
    expect(find.text('Add 2 photos'), findsOneWidget);
    expect(find.textContaining('Step 1'), findsNothing);
    expect(find.text('Optional'), findsNWidgets(3));
    expect(find.text('1 / 5'), findsOneWidget);
    expect(_nextDimmed(tester), isTrue);

    await tester.tap(find.byKey(const Key('add-dog-library')));
    await tester.pumpAndSettle();

    expect(find.text('2 / 5'), findsOneWidget);
    expect(_nextDimmed(tester), isFalse);

    await tester.tap(find.byKey(const Key('add-dog-next')));
    await tester.pumpAndSettle();

    expect(h.next, [a, b]);
    expect(h.changes.last, [a, b]);
  });

  testWidgets('Library pick is capped at remaining slots', (tester) async {
    final initial = [_photo(1), _photo(2), _photo(3)];
    final extras = [_photo(4), _photo(5), _photo(6), _photo(7)];
    final lib = _RecordingLibrary(picked: extras);
    final h = await _pump(tester, library: lib, initial: initial);

    expect(find.text('3 / 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('add-dog-library')));
    await tester.pumpAndSettle();

    expect(lib.limits, [2]);
    expect(find.text('5 / 5'), findsOneWidget);
    expect(h.changes.last.length, kMaxDogPhotos);
  });

  testWidgets('tapping a photo offers Make key and Remove', (tester) async {
    final a = _shot(), b = _shot();
    final h = await _pump(
      tester,
      library: _RecordingLibrary(),
      initial: [a, b],
    );

    await tester.tap(find.byKey(const ValueKey('add-dog-slot-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-dog-photo-make-key')));
    await tester.pumpAndSettle();

    expect(h.changes.last, [b, a]);

    await tester.tap(find.byKey(const ValueKey('add-dog-slot-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-dog-photo-make-key')), findsNothing);
    await tester.tap(find.byKey(const Key('add-dog-photo-remove')));
    await tester.pumpAndSettle();

    expect(h.changes.last, [a]);
    expect(find.text('1 / 5'), findsOneWidget);
    expect(_nextDimmed(tester), isTrue);
  });

  testWidgets('Cancel calls onCancel directly, or confirms when photos added',
      (tester) async {
    final hClean = await _pump(tester, library: _RecordingLibrary());
    await tester.tap(find.byKey(const Key('add-dog-cancel')));
    await tester.pumpAndSettle();
    expect(hClean.cancelled, 1);

    final hDirty = await _pump(
      tester,
      library: _RecordingLibrary(picked: [_shot()]),
    );
    await tester.tap(find.byKey(const Key('add-dog-library')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('add-dog-cancel')));
    await tester.pumpAndSettle();
    expect(find.text(CameraWords.discardTitle), findsOneWidget);

    await tester.tap(find.text(CameraWords.keepAdding));
    await tester.pumpAndSettle();
    expect(hDirty.cancelled, 0);

    await tester.tap(find.byKey(const Key('add-dog-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(CameraWords.discard));
    await tester.pumpAndSettle();
    expect(hDirty.cancelled, 1);
  });

  test('default opener uses AddDogPhotosPage; override still works', () {
    final defaultContainer = ProviderContainer();
    addTearDown(defaultContainer.dispose);
    final opener = defaultContainer.read(addDogOpenerProvider);
    final albumWidget = opener(
      camera: false,
      initial: const [],
      onNext: (_) {},
      onCancel: () {},
      onChanged: (_) {},
    );
    final cameraWidget = opener(
      camera: true,
      initial: const [],
      onNext: (_) {},
      onCancel: () {},
      onChanged: (_) {},
    );
    expect(albumWidget, isA<AddDogPhotosPage>());
    expect(cameraWidget, isA<DogCameraPage>());

    const fake = SizedBox(key: Key('fake-opener'));
    final overrideContainer = ProviderContainer(
      overrides: [
        addDogOpenerProvider.overrideWithValue(({
          required bool camera,
          required List<CameraShot> initial,
          required ValueChanged<List<CameraShot>> onNext,
          required VoidCallback onCancel,
          required ValueChanged<List<CameraShot>> onChanged,
          Key? key,
        }) =>
            fake),
      ],
    );
    addTearDown(overrideContainer.dispose);
    final overrideWidget = overrideContainer.read(addDogOpenerProvider)(
      camera: false,
      initial: const [],
      onNext: (_) {},
      onCancel: () {},
      onChanged: (_) {},
    );
    expect(overrideWidget, same(fake));
  });

  testWidgets('photos turned off: the library button says so (sb43)', (tester) async {
    await _pump(tester, library: _DeniedLibrary());
    await tester.tap(find.byKey(const Key('add-dog-library')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('can’t see your photos'), findsOneWidget);
  });

  testWidgets('a screen reader hears on Next what is missing (sb43)', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, library: _RecordingLibrary(), initial: [_shot()]);
    final next = tester
        .getSemantics(find.byKey(const Key('add-dog-next')))
        .getSemanticsData(); // with what is merged into it
    expect(next.label, 'Next');
    expect(next.hint, CameraWords.tooFew(1));
    semantics.dispose();
  });

  testWidgets('the camera page leaves out a repeated library photo too (sb43)',
      (tester) async {
    final a = _photo(1);
    final b = _photo(2);
    final changes = <List<CameraShot>>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dogLibraryProvider.overrideWithValue(_RecordingLibrary(picked: [_photo(1), b])),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: DogCameraPage(
          initial: [a],
          onNext: (_) {},
          onCancel: () {},
          onChanged: changes.add,
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byType(GalleryThumb));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(changes.last, [a, b]);
    expect(find.text('That photo is already here, so it was left out.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Next with one photo says what is missing (sb43)', (tester) async {
    final h = await _pump(tester, library: _RecordingLibrary(), initial: [_shot()]);
    await tester.tap(find.byKey(const Key('add-dog-next')));
    await tester.pumpAndSettle();
    expect(find.text(CameraWords.tooFew(1)), findsOneWidget);
    expect(h.next, isNull);
  });

  testWidgets('the same photo picked again is left out, and said (sb43)', (tester) async {
    final a = _shot();
    final h = await _pump(tester,
        library: _RecordingLibrary(picked: [_shot()]), initial: [a]);
    await tester.tap(find.byKey(const Key('add-dog-library')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 5'), findsOneWidget);
    expect(find.textContaining('already here'), findsOneWidget);
    expect(h.changes, isEmpty);
  });
}
