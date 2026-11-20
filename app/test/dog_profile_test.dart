import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/application/identity_line.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/dog_profile/presentation/remove_dog.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/my_dogs/presentation/my_dogs_screen.dart';

import 'fakes/fake_comments_repository.dart';

// F006-T6: identity-line composition units + registrant/visitor/not-found
// widget renders, all against fakes (ADR-0016).

Dog _dog({
  String id = 'd1',
  String name = 'Bruno',
  String sex = 'male',
  String ageBand = 'adult',
  String earNotch = 'yes',
  String collar = 'unsure',
  List<String> temperamentTags = const ['friendly'],
  String registeredBy = 'alice',
  String? notes,
  String status = 'active',
  DateTime? archivedAt,
}) =>
    Dog(
      id: id,
      name: name,
      status: status,
      archivedAt: archivedAt,
      sex: sex,
      ageBand: ageBand,
      earNotch: earNotch,
      collar: collar,
      temperamentTags: temperamentTags,
      registeredBy: registeredBy,
      notes: notes,
    );

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository(this._dogs, [this.photos = const []]);
  final List<Dog> _dogs;
  final List<DogPhotoDoc> photos;
  final keyPhotos = <(String, String, KeyFrame)>[];

  @override
  // Like the real query: only active dogs.
  Stream<List<Dog>> watchDogs() =>
      Stream.value(_dogs.where((d) => !d.isArchived).toList());

  @override
  Future<String> registerDog(DogDraft draft,
          {required String registeredBy, PhotoSaved? onPhotoSaved}) async =>
      'new-id';

  @override
  Future<Dog?> getDog(String id) async {
    for (final dog in _dogs) {
      if (dog.id == id) return dog;
    }
    return null;
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(photos);

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {}

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}

  @override
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}

  @override
  Future<void> setKeyPhoto(String dogId,
      {required String photoId,
      required Uint8List photo,
      required KeyFrame frame}) async {
    keyPhotos.add((dogId, photoId, frame));
  }
  final archived = <String>[];

  @override
  Future<void> archiveDog(String dogId) async => archived.add(dogId);
  final restored = <String>[];
  @override
  Future<void> restoreDog(String dogId) async => restored.add(dogId);
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) =>
      Stream.value(_dogs.where((d) => d.isArchived).toList());
}

class _NamedUserRepository implements UserRepository {
  _NamedUserRepository(this.names);
  final Map<String, String> names;

  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => names[uid];

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

Widget _app(
  Dog? dog, {
  String? viewerUid,
  Map<String, String> names = const {},
  String route = 'd1',
  ThemeMode themeMode = ThemeMode.light,
  double textScale = 1.0,
  _FakeDogRepository? repo,
  Widget? home,
}) {
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(
        FakeAuthRepository(
          initialUser: viewerUid == null
              ? null
              : AppUser(uid: viewerUid, displayName: 'Viewer'),
        ),
      ),
      dogRepositoryProvider
          .overrideWithValue(repo ?? _FakeDogRepository([?dog])),
      dogVisionProvider.overrideWithValue(FakeDogVision()),
      userRepositoryProvider.overrideWithValue(_NamedUserRepository(names)),
      // The comments section at the bottom of the profile (F-016).
      commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
    ],
    child: MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: themeMode,
      // Dynamic Type: the profile must hold at 1.5x without overflow.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      // The real app's router resolves auth before any screen; watching the
      // controller here stands in for that so `currentUserProvider` is settled.
      home: Consumer(
        builder: (context, ref, child) {
          ref.watch(authControllerProvider);
          return child!;
        },
        child: home ?? DogProfileScreen(dogId: route),
      ),
    ),
  );
}

void main() {
  group('identityLine', () {
    test('composes known fields with separators', () {
      expect(
        identityLine(_dog(sex: 'female', ageBand: 'puppy', earNotch: 'yes')),
        'Female · Puppy · Ear-notched',
      );
    });

    test('never renders the word "unknown"', () {
      expect(
        identityLine(_dog(sex: 'unknown', ageBand: 'unknown', earNotch: 'no')),
        '',
      );
    });

    test('collar joins only when definitely present', () {
      expect(
        identityLine(_dog(sex: 'male', ageBand: 'adult', earNotch: 'unsure',
            collar: 'yes')),
        'Male · Adult · Collared',
      );
      expect(
        identityLine(_dog(sex: 'male', ageBand: 'adult', earNotch: 'unsure',
            collar: 'unsure')),
        'Male · Adult',
      );
    });
  });

  group('DogProfileScreen', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      // Tall viewport: profile content below the gallery must exist for
      // finders (lazy ListView children aren't built off-screen).
      tester.view.physicalSize = const Size(810, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    testWidgets('shows identity, chips, notes, and attribution to a visitor',
        (tester) async {
      await pump(tester, _app(
        _dog(notes: 'Waits outside the bakery'),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
      ));

      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('Male · Adult · Ear-notched'), findsOneWidget);
      expect(find.text('Friendly'), findsOneWidget);
      expect(find.text('Waits outside the bakery'), findsOneWidget);
      expect(find.textContaining('Registered by Alice K'), findsOneWidget);
      // Visitor: no edit affordances (AC1).
      expect(find.byTooltip('Edit details'), findsNothing);
      expect(find.text('Add photo'), findsNothing);
    });

    testWidgets('registrant sees the edit controls, and no nose nudge',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'alice'));

      expect(find.byTooltip('Edit details'), findsOneWidget);
      expect(find.text('Add photo'), findsOneWidget);
      // Nose capture was dropped (ADR-0022): no nudge, even with no nose print.
      expect(find.textContaining('nose print'), findsNothing);
    });

    testWidgets('avoid tag renders the caution banner prominently (AC2)',
        (tester) async {
      await pump(tester, _app(
        _dog(temperamentTags: const ['avoid']),
        viewerUid: 'bob',
      ));

      expect(find.textContaining('one to avoid'), findsOneWidget);
    });

    testWidgets('the registrant makes another photo the key photo',
        (tester) async {
      String jpeg(int w, int h) => base64Encode(
          img.encodeJpg(img.Image(width: w, height: h)));
      final repo = _FakeDogRepository([
        _dog()
      ], [
        DogPhotoDoc(
            id: 'p1', type: 'body', uploadedBy: 'alice', inlineData: jpeg(40, 30)),
        DogPhotoDoc(
            id: 'p2', type: 'body', uploadedBy: 'alice', inlineData: jpeg(30, 40)),
      ]);
      await pump(tester, _app(null, viewerUid: 'alice', repo: repo));

      expect(find.text('Frame key photo'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make key photo'));
      await tester.pumpAndSettle();
      expect(find.text('Frame the key photo'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      final (dogId, photoId, frame) = repo.keyPhotos.single;
      expect((dogId, photoId), ('d1', 'p2'));
      // A portrait photo gets a 3:4 frame: full width, centred.
      expect(frame.w, closeTo(1, 1e-6));
      expect(frame.h, closeTo(1, 1e-6));
    });

    testWidgets('a dog with registeredBy removed shows "a neighbour" (AC5)',
        (tester) async {
      await pump(tester, _app(
        _dog(registeredBy: ''),
        viewerUid: 'bob',
      ));

      expect(find.textContaining('Registered by a neighbour'), findsOneWidget);
    });

    testWidgets('the profile holds in dark mode (night page)', (tester) async {
      await pump(tester, _app(
        _dog(notes: 'Waits outside the bakery'),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
        themeMode: ThemeMode.dark,
      ));
      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('Waits outside the bakery'), findsOneWidget);
    });

    testWidgets('the profile holds at 1.5x Dynamic Type without overflow',
        (tester) async {
      await pump(tester, _app(
        _dog(notes: 'Waits outside the bakery'),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
        textScale: 1.5,
      ));
      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('Waits outside the bakery'), findsOneWidget);
    });

    testWidgets('bad id lands on the designed not-found state (AC3)',
        (tester) async {
      await pump(tester, _app(null, viewerUid: 'bob', route: 'ghost'));

      expect(find.textContaining('couldn’t find this dog'), findsOneWidget);
    });
  });

  // Round 2 (2026-11-16): "Remove dog" for the owner. It archives at once;
  // photos and comments go for good after 30 days; restore until then.
  group('remove a dog', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(810, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    Future<void> openRemove(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove dog'));
      await tester.pumpAndSettle();
    }

    final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));

    testWidgets('the owner finds "Remove dog" in the app bar menu',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'alice'));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Remove dog'), findsOneWidget);
    });

    testWidgets('a visitor gets no remove, only the report menu',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'bob'));
      expect(find.byTooltip('Options for Bruno'), findsNothing);
    });

    testWidgets('the confirm says what goes now, what goes in 30 days, and how to undo',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openRemove(tester);

      expect(find.text('Remove Bruno?'), findsOneWidget);
      for (final label in ['RIGHT AWAY', 'IN 30 DAYS', 'UNTIL THEN']) {
        expect(
            find.descendant(
                of: find.byType(AlertDialog), matching: find.text(label)),
            findsOneWidget,
            reason: label);
      }
      expect(find.textContaining('Off the map, scans, search and My Dogs'),
          findsOneWidget);
      expect(find.textContaining('Photos and comments are deleted for good'),
          findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.archived, isEmpty);
    });

    testWidgets('confirming removes the dog, and Undo restores it',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openRemove(tester);
      await tester.tap(find.text('Remove Bruno'));
      await tester.pumpAndSettle();
      expect(repo.archived, ['d1']);
      expect(find.text('Bruno was removed.'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d1']);
    });

    testWidgets('a removed dog: the owner can restore it, nobody can comment',
        (tester) async {
      final dog = _dog(status: 'archived', archivedAt: twoDaysAgo);
      final repo = _FakeDogRepository([dog]);
      await pump(tester, _app(dog, viewerUid: 'alice', repo: repo));
      expect(find.text('ARCHIVED'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Add a comment'), findsNothing);

      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Remove dog'), findsNothing);
      await tester.tap(find.text('Restore dog'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d1']);
      expect(find.textContaining('Bruno is back'), findsOneWidget);
    });

    testWidgets('past 30 days there is nothing left to restore',
        (tester) async {
      final dog = _dog(
          status: 'archived',
          archivedAt: DateTime.now().subtract(const Duration(days: 31)));
      await pump(tester, _app(dog, viewerUid: 'alice'));
      expect(find.byTooltip('Options for Bruno'), findsNothing);
    });

    testWidgets('My Dogs lists removed dogs at the bottom, with Restore',
        (tester) async {
      final gone = _dog(
          id: 'd2', name: 'Kaalu', status: 'archived', archivedAt: twoDaysAgo);
      final repo = _FakeDogRepository([_dog(), gone]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice', repo: repo, home: const MyDogsScreen()));

      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('REMOVED'), findsOneWidget);
      expect(find.text('Kaalu'), findsOneWidget);
      expect(find.textContaining('Deleted for good on'), findsOneWidget);
      // The active row comes first.
      expect(tester.getTopLeft(find.text('Bruno')).dy,
          lessThan(tester.getTopLeft(find.text('REMOVED')).dy));

      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d2']);
    });

    testWidgets('My Dogs: swipe left on a row opens the same confirm',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice', repo: repo, home: const MyDogsScreen()));
      await tester.drag(find.text('Bruno'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Remove Bruno?'), findsOneWidget);
      await tester.tap(find.text('Remove Bruno'));
      await tester.pumpAndSettle();
      expect(repo.archived, ['d1']);
    });

    testWidgets('the confirm holds at 1.5x Dynamic Type', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(body: RemoveDogDialog(dog: _dog())),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
