import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/application/identity_line.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/dog_profile/presentation/delete_dog.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';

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
}) =>
    Dog(
      id: id,
      name: name,
      status: status,
      sex: sex,
      ageBand: ageBand,
      earNotch: earNotch,
      collar: collar,
      temperamentTags: temperamentTags,
      registeredBy: registeredBy,
      notes: notes,
    );

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository(this._dogs);
  final List<Dog> _dogs;

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);

  @override
  Future<String> registerDog(DogDraft draft,
          {required String registeredBy}) async =>
      'new-id';

  @override
  Future<Dog?> getDog(String id) async {
    for (final dog in _dogs) {
      if (dog.id == id) return dog;
    }
    return null;
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details) async {}

  @override
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy}) async {}

  final archived = <String>[];

  @override
  Future<void> archiveDog(String dogId) async => archived.add(dogId);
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
        child: DogProfileScreen(dogId: route),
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

  // Round 2 (2026-11-16): an easy-to-find delete for the owner, which archives.
  group('delete a dog', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(810, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    testWidgets('the owner finds "Delete this dog" in the app bar menu',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'alice'));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this dog'), findsOneWidget);
    });

    testWidgets('a visitor gets no delete, only the report menu',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'bob'));
      expect(find.byTooltip('Options for Bruno'), findsNothing);
      expect(find.byType(OwnerDogMenu), findsOneWidget); // present, but empty
    });

    testWidgets('the confirm says what happens to photos, comments and the pin',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete this dog'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Bruno?'), findsOneWidget);
      for (final label in ['MAP PIN', 'SCANS', 'MY DOGS', 'PHOTOS', 'COMMENTS']) {
        expect(
            find.descendant(
                of: find.byType(AlertDialog), matching: find.text(label)),
            findsOneWidget,
            reason: label);
      }
      // Honest about what V1 keeps: nothing is claimed as erased.
      expect(find.textContaining('Kept, not erased'), findsNWidgets(2));

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.archived, isEmpty);
    });

    testWidgets('confirming archives the dog', (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete this dog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Bruno'));
      await tester.pumpAndSettle();
      expect(repo.archived, ['d1']);
      expect(find.text('Bruno was deleted.'), findsOneWidget);
    });

    testWidgets('an archived dog offers no delete and takes no new comments',
        (tester) async {
      await pump(
          tester, _app(_dog(status: 'archived'), viewerUid: 'alice'));
      expect(find.byTooltip('Options for Bruno'), findsNothing);
      expect(find.text('ARCHIVED'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Add a comment'), findsNothing);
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
        home: Scaffold(body: DeleteDogDialog(dog: _dog())),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
