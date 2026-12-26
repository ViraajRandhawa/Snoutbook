import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/camera/dog_album_page.dart';
import 'package:pawid/core/camera/dog_library.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/theme/app_theme.dart';

import '../../fakes/bad_names.dart';
import '../../fakes/small_phone.dart';

// A 1x1 PNG, so thumbnails decode like real ones.
final _png = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

LibraryPhoto _photo(String id, {bool dog = true}) => LibraryPhoto(id: id, thumb: _png, dog: dog);

CameraShot _shot() => CameraShot(bytes: _png, source: ShotSource.library);

class _Harness {
  List<CameraShot>? next;
  final changes = <List<CameraShot>>[];
  var cancelled = 0;
}

Future<_Harness> _pump(WidgetTester tester, FakeDogLibrary library, {bool settle = true}) async {
  tester.view
    ..physicalSize = const Size(390 * 3, 844 * 3)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final h = _Harness();
  await tester.pumpWidget(ProviderScope(
    overrides: [dogLibraryProvider.overrideWithValue(library)],
    child: MaterialApp(
      theme: buildDarkTheme(),
      home: DogAlbumPage(
        onNext: (shots) => h.next = shots,
        onCancel: () => h.cancelled++,
        onChanged: h.changes.add,
      ),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return h;
}

void main() {
  testWidgets('dog photos: pick two in order, Next hands them over', (tester) async {
    final a = _shot(), b = _shot();
    final library = FakeDogLibrary(
      photos: [_photo('a'), _photo('b'), _photo('cat', dog: false)],
      shots: {'a': a, 'b': b},
    );
    final h = await _pump(tester, library);

    expect(find.text(AlbumWords.title), findsOneWidget);
    expect(find.text(AlbumWords.dogPhotos), findsOneWidget);
    expect(find.byKey(const ValueKey('library:cat')), findsNothing,
        reason: 'with dog photos found, only those are shown');
    expect(find.byType(LiveCameraTile), findsOneWidget);

    // Next is off below two photos.
    await tester.tap(find.text(CameraWords.next));
    expect(h.next, isNull);

    await tester.tap(find.byKey(const ValueKey('library:b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library:a')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('library:b')), matching: find.text('1')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('library:a')), matching: find.text('2')),
        findsOneWidget);
    expect(h.changes.last, [b, a]);

    await tester.tap(find.text('${CameraWords.next} (2)'));
    expect(h.next, [b, a], reason: '[0] is the KEY photo: the first picked');
  });

  testWidgets('every photo has a name of its own, and says when it is picked',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final library = FakeDogLibrary(
      photos: [_photo('a'), _photo('b'), _photo('c')],
      shots: {'b': _shot()},
    );
    await _pump(tester, library);
    expect(badNames(tester), isEmpty);
    await tester.tap(find.byKey(const ValueKey('library:b')));
    await tester.pumpAndSettle();
    expect(badNames(tester), isEmpty);
    expect(find.bySemanticsLabel(RegExp('^Dog photo 2, picked as photo 1')),
        findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the last tile fits at the largest text (sb52)', (tester) async {
    smallPhoneLargestText(tester);
    await _pump(tester, FakeDogLibrary(photos: [_photo('x')]));
    expect(find.text(AlbumWords.allPhotos), findsOneWidget);
    expect(tester.takeException(), isNull);
    // "Cancel" is on one line, inside the bar.
    final cancel = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.text(AlbumWords.cancel), matching: find.byType(RichText)));
    expect(
        cancel.getBoxesForSelection(const TextSelection(
            baseOffset: 0, extentOffset: AlbumWords.cancel.length)),
        hasLength(1));
    final bar = tester.getRect(find.byType(AppBar));
    final words = tester.getRect(find.text(AlbumWords.cancel));
    expect(words.top, greaterThanOrEqualTo(bar.top));
    expect(words.bottom, lessThanOrEqualTo(bar.bottom));
  });

  testWidgets('deselecting renumbers the rest', (tester) async {
    final a = _shot(), b = _shot(), c = _shot();
    final library = FakeDogLibrary(
      photos: [_photo('a'), _photo('b'), _photo('c')],
      shots: {'a': a, 'b': b, 'c': c},
    );
    final h = await _pump(tester, library);
    for (final id in ['a', 'b', 'c']) {
      await tester.tap(find.byKey(ValueKey('library:$id')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('library:a')));
    await tester.pumpAndSettle();
    expect(h.changes.last, [b, c]);
    expect(find.descendant(of: find.byKey(const ValueKey('library:b')), matching: find.text('1')),
        findsOneWidget);
  });

  testWidgets('no dog photos: the newest photos instead', (tester) async {
    await _pump(tester, FakeDogLibrary(photos: [_photo('x', dog: false)]));
    expect(find.text(AlbumWords.recentPhotos), findsOneWidget);
    expect(find.byKey(const ValueKey('library:x')), findsOneWidget);
  });

  testWidgets('first open: thumbnails at once, dog photos once Vision answers', (tester) async {
    final gate = Completer<void>();
    final library = FakeDogLibrary(
      photos: [_photo('a'), _photo('cat', dog: false)],
    )
      ..unchecked = true
      ..flagsGate = gate;
    await _pump(tester, library, settle: false);
    expect(find.text(AlbumWords.recentPhotos), findsOneWidget);
    expect(find.byKey(const ValueKey('library:a')), findsOneWidget);
    expect(find.byKey(const ValueKey('library:cat')), findsOneWidget,
        reason: 'all thumbnails show while dogs are still being looked for');

    gate.complete();
    await tester.pumpAndSettle();
    expect(library.flagCalls, 1);
    expect(find.text(AlbumWords.dogPhotos), findsOneWidget);
    expect(find.byKey(const ValueKey('library:cat')), findsNothing);
  });

  testWidgets('known dog flags: no Vision call', (tester) async {
    final library = FakeDogLibrary(photos: [_photo('a'), _photo('cat', dog: false)]);
    await _pump(tester, library);
    expect(library.flagCalls, 0);
    expect(find.text(AlbumWords.dogPhotos), findsOneWidget);
  });

  testWidgets('asks for Photos once on open; denied shows Allow Photos', (tester) async {
    final library = FakeDogLibrary(
      access: LibraryAccess.notDetermined,
      afterRequest: LibraryAccess.denied,
    );
    await _pump(tester, library);
    expect(library.requests, 1);
    expect(find.text(AlbumWords.allowPhotos), findsOneWidget);
    expect(find.text(CameraWords.choosePhoto), findsOneWidget);
    expect(find.byType(LiveCameraTile), findsOneWidget);
  });

  testWidgets('limited access: Manage opens the limited picker', (tester) async {
    final library = FakeDogLibrary(access: LibraryAccess.limited, photos: [_photo('a')]);
    await _pump(tester, library);
    await tester.tap(find.text(AlbumWords.manage));
    await tester.pumpAndSettle();
    expect(library.manages, 1);
  });

  testWidgets('no library (Android): live tile and Choose a photo', (tester) async {
    final picked = _shot();
    final library = FakeDogLibrary(access: LibraryAccess.unsupported, picked: [picked]);
    final h = await _pump(tester, library);
    expect(find.text(AlbumWords.allowPhotos), findsNothing);
    await tester.tap(find.text(CameraWords.choosePhoto));
    await tester.pumpAndSettle();
    expect(h.changes.last, [picked]);
  });

  testWidgets('Cancel with photos asks first', (tester) async {
    final a = _shot();
    final h = await _pump(tester, FakeDogLibrary(photos: [_photo('a')], shots: {'a': a}));
    await tester.tap(find.byKey(const ValueKey('library:a')));
    await tester.pumpAndSettle();

    await tester.tap(find.text(AlbumWords.cancel));
    await tester.pumpAndSettle();
    expect(find.text(CameraWords.discardTitle), findsOneWidget);
    await tester.tap(find.text(CameraWords.keepAdding));
    await tester.pumpAndSettle();
    expect(h.cancelled, 0);

    await tester.tap(find.text(AlbumWords.cancel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(CameraWords.discard));
    await tester.pumpAndSettle();
    expect(h.cancelled, 1);
  });

  testWidgets('Cancel with nothing picked leaves at once', (tester) async {
    final h = await _pump(tester, FakeDogLibrary());
    await tester.tap(find.text(AlbumWords.cancel));
    await tester.pumpAndSettle();
    expect(find.text(CameraWords.discardTitle), findsNothing);
    expect(h.cancelled, 1);
  });

  testWidgets('Next with one photo says a second is needed, and goes nowhere (12-16)',
      (tester) async {
    final a = _shot();
    final h = await _pump(tester, FakeDogLibrary(photos: [_photo('a')], shots: {'a': a}));
    await tester.tap(find.byKey(const ValueKey('library:a')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('${CameraWords.next} (1)'));
    await tester.pump();
    expect(find.byKey(const Key('too-few-photos')), findsOneWidget);
    expect(find.text(CameraWords.tooFew(1)), findsOneWidget);
    expect(h.next, isNull);
    expect(h.changes.last, [a], reason: 'the photo stays picked');
  });

  testWidgets("the camera's dimmed Next pill says what's missing when tapped",
      (tester) async {
    var tooFew = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Scaffold(
        body: Center(
          child: NextPill(count: 1, onPressed: null, onTooFew: () => tooFew++),
        ),
      ),
    ));
    await tester.tap(find.byType(NextPill));
    expect(tooFew, 1);
  });
}
