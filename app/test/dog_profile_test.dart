import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:pawid/core/camera/camera_shot.dart'
    show kMaxDogPhotos, kMinDogPhotos;
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/images/image_pipeline.dart'
    show galleryPickProvider, imageCaptureProvider;
import 'package:pawid/core/widgets/key_photo_framer.dart' show FramedPhoto;
import 'package:pawid/data/ai_client/ai_client.dart'
    show PhotoKeptException, PhotoKeptReason;
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/supabase/refusal.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/data/users/username_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/application/identity_line.dart';
import 'package:pawid/features/dog_profile/application/swipe_hint.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/core/widgets/notebook/notebook_objects.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/dog_profile/presentation/remove_dog.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/dog_profile/presentation/photo_editor.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/my_dogs/presentation/my_dogs_screen.dart';

import 'fakes/fake_comments_repository.dart';
import 'fakes/fake_confirmation_repository.dart';
import 'fakes/fake_username_repository.dart';
import 'fakes/bad_names.dart';
import 'fakes/spoken.dart';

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
      // A place the owner set: My dogs doesn't ask where it lives.
      homeSource: HomeSource.pin,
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

  /// Holds the dog's page while it loads.
  Completer<void>? getGate;

  @override
  Future<Dog?> getDog(String id) async {
    await getGate?.future;
    if (getFails) throw Exception('offline');
    for (final dog in _dogs) {
      if (dog.id == id) return dog;
    }
    return null;
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) =>
      photoStream ?? Stream.value(photos);

  /// Stands in for the photo list when a test controls when it arrives.
  Stream<List<DogPhotoDoc>>? photoStream;

  bool getFails = false;

  /// What updateDetails throws, if anything.
  Object? updateFails;

  /// Every edit saved.
  final edits = <DogDetails>[];

  /// Holds a Save until the test lets it go.
  Completer<void>? updateGate;

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {
    await updateGate?.future;
    final fails = updateFails;
    if (fails != null) throw fails;
    edits.add(details);
  }

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}

  /// Every photo write, in order (sb26): `add:n`, `key:id`, `delete:id`.
  final log = <String>[];
  final added = <List<Uint8List>>[];
  final addIds = <List<String>?>[];

  /// What deletePhoto throws, if anything (the service's 409 or a failure).
  Object? deleteFails;

  /// What addBodyPhotos throws, if anything.
  Object? addFails;

  /// Hold an upload or a removal until the test lets it go (sb31).
  Completer<void>? addGate;
  Completer<void>? deleteGate;

  /// How many photos each add says are held for a review.
  int addHeld = 0;

  @override
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy, List<String>? photoIds}) async {
    log.add('add:${photos.length}');
    added.add(photos);
    addIds.add(photoIds);
    await addGate?.future;
    final fails = addFails;
    if (fails != null) throw fails;
    return addHeld;
  }

  @override
  Future<void> deletePhoto(String dogId, String photoId) async {
    await deleteGate?.future;
    final fails = deleteFails;
    if (fails != null) throw fails;
    log.add('delete:$photoId');
  }

  @override
  Future<void> setKeyPhoto(String dogId,
      {required String photoId,
      required Uint8List photo,
      required KeyFrame frame}) async {
    log.add('key:$photoId');
    keyPhotos.add((dogId, photoId, frame));
  }
  @override
  Future<void> setPhotoFrame(String dogId,
      {required String photoId, required KeyFrame frame}) async {
    photoFrames.add((dogId, photoId, frame));
  }
  final photoFrames = <(String, String, KeyFrame)>[];
  final archived = <String>[];

  @override
  Future<void> archiveDog(String dogId) async => archived.add(dogId);
  final restored = <String>[];
  @override
  Future<void> restoreDog(String dogId) async => restored.add(dogId);
  final deleted = <String>[];

  /// Called as the delete starts (a list dropping the dog's row), and held
  /// until the test lets it go.
  VoidCallback? onDelete;
  Completer<void>? deleteDogGate;
  @override
  Future<bool> deleteDog(String dogId) async {
    deleted.add(dogId);
    onDelete?.call();
    await deleteDogGate?.future;
    return false;
  }
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) =>
      Stream.value(_dogs.where((d) => d.isArchived).toList());
  @override
  Stream<List<Dog>> watchMyDogs(String uid) => Stream.value(_dogs
      .where((d) => !d.isArchived && d.registeredBy == uid)
      .toList());
}

/// Whether the dog has a map pin; an error when that can't be read.
class _Pins implements MapPinRepository {
  _Pins(this.pin);
  final Future<MapPin?> Function() pin;

  @override
  Stream<MapPin?> watchPin(String dogId) => Stream.fromFuture(pin());

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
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
  Map<String, String>? usernames,
  String route = 'd1',
  ThemeMode themeMode = ThemeMode.light,
  double textScale = 1.0,
  bool reduceMotion = false,
  _FakeDogRepository? repo,
  Widget? home,
  FakeDogVision? vision,
  Stream<Uint8List> Function(int limit)? galleryPick,
  Future<Uint8List?> Function(ImageSource)? capture,
  Future<Uint8List?> Function(DogPhotoDoc)? photoBytes,
  MapPinRepository? pins,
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
      dogVisionProvider.overrideWithValue(vision ?? FakeDogVision()),
      if (galleryPick != null) galleryPickProvider.overrideWithValue(galleryPick),
      if (capture != null) imageCaptureProvider.overrideWithValue(capture),
      if (photoBytes != null) photoBytesProvider.overrideWithValue(photoBytes),
      if (pins != null) mapPinRepositoryProvider.overrideWithValue(pins),
      userRepositoryProvider.overrideWithValue(_NamedUserRepository(names)),
      if (usernames != null)
        usernameRepositoryProvider
            .overrideWithValue(FakeUsernameRepository(names: usernames)),
      // The comments section at the bottom of the profile (F-016).
      commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      confirmationRepositoryProvider
          .overrideWithValue(FakeConfirmationRepository()),
    ],
    child: MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: themeMode,
      // Dynamic Type: the profile must hold at 1.5x without overflow.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: reduceMotion),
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
  test('the typed name matches through curly quotes, dashes and spaces (L11)',
      () {
    expect(sameTyped(' ollie’s ', "Ollie's"), isTrue);
    expect(sameTyped('Mini – Moo', 'Mini - Moo'), isTrue);
    expect(sameTyped('Mini  Moo', 'Mini Moo'), isTrue);
    expect(sameTyped('Ollie', "Ollie's"), isFalse);
  });

  test('after I change my name, my dog page says the new one (sb43)', () async {
    final names = {'me': 'Asha'};
    var me = const AppUser(uid: 'me', displayName: 'Asha');
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((ref) => me),
      userRepositoryProvider.overrideWithValue(_NamedUserRepository(names)),
    ]);
    addTearDown(container.dispose);
    container.listen(registrantNameProvider('me'), (_, _) {});
    expect(await container.read(registrantNameProvider('me').future), 'Asha');

    names['me'] = 'Asha Rao';
    me = const AppUser(uid: 'me', displayName: 'Asha Rao');
    container.invalidate(currentUserProvider);
    expect(await container.read(registrantNameProvider('me').future), 'Asha Rao');
  });

  testWidgets('a dog that could not load has a Try again that works (sb43)',
      (tester) async {
    final repo = _FakeDogRepository([_dog()])..getFails = true;
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        dogRepositoryProvider.overrideWithValue(repo),
        userRepositoryProvider.overrideWithValue(_NamedUserRepository(const {})),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
      ],
      child: MaterialApp(
          theme: buildLightTheme(), home: DogProfileScreen(dogId: _dog().id)),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('dog-retry')), findsOneWidget);

    repo.getFails = false;
    await tester.tap(find.byKey(const Key('dog-retry')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('dog-retry')), findsNothing);
    expect(find.text(_dog().name), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2)); // the page's keep-alive
  });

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

    Future<void> openEdit(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Edit details'));
      await tester.pumpAndSettle();
    }

    Future<void> openPhoto(WidgetTester tester, String id) async {
      await tester.tap(find.byKey(Key('edit-photo-$id')));
      await tester.pumpAndSettle();
    }

    Future<void> act(WidgetTester tester, String id, String action) async {
      await openPhoto(tester, id);
      await tester.tap(find.byKey(Key(action)));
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

    testWidgets('"Registered by" adds the username once there is one (sb39)',
        (tester) async {
      await pump(tester, _app(
        _dog(),
        viewerUid: 'bob',
        names: {'alice': 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ'},
        usernames: {'alice': 'gurpreet'},
      ));
      expect(find.textContaining('Registered by ਗੁਰਪ੍ਰੀਤ ਕੌਰ (@gurpreet)'),
          findsOneWidget);
    });

    testWidgets('"Registered by" without a username yet: the name alone',
        (tester) async {
      await pump(tester, _app(
        _dog(),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
        usernames: const {},
      ));
      expect(find.textContaining('Registered by Alice K'), findsOneWidget);
      expect(find.textContaining('(@'), findsNothing);
    });

    String comment(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    testWidgets('a comment being written stays when the page gains a line '
        '(sb49)', (tester) async {
      final dogs = [_dog()];
      await pump(tester,
          _app(null, viewerUid: 'alice', repo: _FakeDogRepository(dogs)));
      await tester.enterText(find.byType(TextField), 'Fed him');
      // As Edit dog does after a Save.
      dogs[0] = _dog(notes: 'Likes bread');
      ProviderScope.containerOf(tester.element(find.byType(DogProfileScreen)))
          .invalidate(dogByIdProvider('d1'));
      await tester.pumpAndSettle();
      expect(find.text('Likes bread'), findsOneWidget);
      expect(comment(tester), 'Fed him');
    });

    testWidgets('a comment being written stays when it was scrolled away '
        '(sb49)', (tester) async {
      await pump(
          tester,
          _app(_dog(notes: 'Waits outside the bakery every morning. ' * 30),
              viewerUid: 'bob'));
      await tester.enterText(find.byType(TextField), 'Fed him');
      FocusManager.instance.primaryFocus?.unfocus(); // the keyboard put away
      await tester.pumpAndSettle();

      // A phone's height: the comments are far below the photo.
      tester.view.physicalSize = const Size(810, 500);
      await tester.pumpAndSettle();
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      for (var i = 0; i < 3; i++) {
        page.jumpTo(page.maxScrollExtent); // an estimate at first
        await tester.pumpAndSettle();
      }
      expect(comment(tester), 'Fed him');
    });

    testWidgets('no "Dog profile" title; the name moves into the bar on scroll',
        (tester) async {
      tester.view.physicalSize = const Size(400, 520);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(
        _dog(notes: 'Waits outside the bakery every morning. ' * 30),
        viewerUid: 'bob',
      ));
      await tester.pumpAndSettle();

      expect(find.text('Dog profile'), findsNothing);
      expect(find.byKey(const Key('dog-bar-title')), findsNothing);
      expect(find.text('Bruno'), findsOneWidget);

      final list = find.byType(Scrollable).first;
      double pixels() => tester.state<ScrollableState>(list).position.pixels;
      for (var i = 0;
          i < 8 && find.byKey(const Key('dog-bar-title')).evaluate().isEmpty;
          i++) {
        await tester.drag(list, const Offset(0, -150));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('dog-bar-title')), findsOneWidget,
          reason: 'scrolled ${pixels()}, name at '
              '${tester.getBottomLeft(find.text('Bruno').first)}');

      for (var i = 0; i < 10 && pixels() > 0; i++) {
        await tester.drag(list, const Offset(0, 300));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('dog-bar-title')), findsNothing);
    });

    group('Edit asks before it drops what was typed (sb52)', () {
      const ask = 'Discard your changes?';
      final sheet = find.text('Edit Bruno');

      Future<void> edit(WidgetTester tester, {bool change = true}) async {
        await pump(tester, _app(_dog(), viewerUid: 'alice'));
        await openEdit(tester);
        if (!change) return;
        await tester.enterText(
            find.widgetWithText(TextFormField, 'Bruno'), 'Bruno Singh');
        await tester.pump();
      }

      final ways = <String, Future<void> Function(WidgetTester)>{
        'Close': (tester) async =>
            tester.semantics.tap(find.semantics.byLabel('Close')),
        'a tap outside': (tester) => tester.tapAt(const Offset(400, 20)),
        'a fling down': (tester) => tester.fling(
            find.byKey(const Key('spring-sheet-handle')),
            const Offset(0, 300),
            2000),
      };
      for (final MapEntry(key: way, value: close) in ways.entries) {
        testWidgets('$way: asks, and keeps the words', (tester) async {
          final semantics = tester.ensureSemantics();
          await edit(tester);
          await close(tester);
          await tester.pumpAndSettle();
          expect(find.text(ask), findsOneWidget);
          await tester.tap(find.text('Keep editing'));
          await tester.pumpAndSettle();
          expect(find.text(ask), findsNothing);
          expect(sheet.hitTestable(), findsOneWidget);
          expect(find.text('Bruno Singh'), findsOneWidget);

          await close(tester);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Discard'));
          await tester.pumpAndSettle();
          expect(sheet, findsNothing);
          semantics.dispose();
        });

        testWidgets('$way: nothing changed, nothing asked', (tester) async {
          final semantics = tester.ensureSemantics();
          await edit(tester, change: false);
          await close(tester);
          await tester.pumpAndSettle();
          expect(find.text(ask), findsNothing);
          expect(sheet, findsNothing);
          semantics.dispose();
        });
      }

      testWidgets('largest text on a small phone: both answers are on the '
          'screen', (tester) async {
        await edit(tester);
        await tester.tapAt(const Offset(400, 20));
        await tester.pumpAndSettle();
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 568);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        // Only the question counts here, not the page behind it.
        tester.takeException();
        for (final answer in ['Keep editing', 'Discard']) {
          final r = tester.getRect(find.widgetWithText(TextButton, answer));
          expect(r.top, greaterThanOrEqualTo(0));
          expect(r.bottom, lessThanOrEqualTo(568));
        }
      });

      testWidgets('Save closes it without asking', (tester) async {
        await edit(tester);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text(ask), findsNothing);
        expect(sheet, findsNothing);
      });

      testWidgets('typed back to what it was: nothing asked', (tester) async {
        await edit(tester);
        await tester.enterText(
            find.widgetWithText(TextFormField, 'Bruno Singh'), 'Bruno');
        await tester.pump();
        await tester.tapAt(const Offset(400, 20));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
      });
    });

    testWidgets('a screen reader can jump between the parts of the page '
        '(sb52)', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, _app(
        _dog(notes: 'Waits outside the bakery'),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
      ));
      expect(headings(tester), ['Bruno', 'NOTES', 'COMMENTS']);
      semantics.dispose();
    });

    testWidgets('the page is read one thing at a time, top to bottom (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, _app(
        _dog(notes: 'Waits outside the bakery'),
        viewerUid: 'bob',
        names: {'alice': 'Alice K'},
      ));
      expect(
        spoken(tester),
        containsAllInOrder([
          'Bruno',
          'Male · Adult · Ear-notched',
          'Friendly',
          'Sex\nMale',
          'Age\nAdult',
          'Ear notch\nYes',
          'Collar\nUnsure',
          'NOTES',
          'Waits outside the bakery',
          'COMMENTS',
          'No comments yet.',
        ]),
      );
      semantics.dispose();
    });

    testWidgets('a wait is said after a second, not before (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final repo = _FakeDogRepository([_dog()])..getGate = Completer<void>();
      await tester.pumpWidget(_app(null, viewerUid: 'bob', repo: repo));
      await tester.pump(const Duration(milliseconds: 500));
      expect(announced(tester), isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(announced(tester), ['Loading']);
      repo.getGate!.complete();
      await tester.pumpAndSettle();
      expect(announced(tester), isEmpty);
      semantics.dispose();
    });

    testWidgets('an edit that did not save is announced (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final repo = _FakeDogRepository([_dog()])
        ..updateFails = Exception('offline');
      await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
      await openEdit(tester);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final words =
          tester.widget<Text>(find.byKey(const Key('edit-error'))).data;
      expect(announced(tester), [words]);
      semantics.dispose();
    });

    testWidgets('the Edit sheet has headings (sb52)', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, _app(_dog(), viewerUid: 'alice'));
      await openEdit(tester);
      expect(
        headings(tester),
        containsAllInOrder(
            ['Edit Bruno', 'PHOTOS', 'TEMPERAMENT', 'WHERE BRUNO LIVES']),
      );
      semantics.dispose();
    });

    testWidgets('registrant sees the edit controls, and no nose nudge',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'alice'));

      expect(find.byTooltip('Edit details'), findsOneWidget);
      // Photos are managed in the Edit sheet, not on the page.
      expect(find.byKey(const Key('add-photo')), findsNothing);
      await openEdit(tester);
      expect(find.byKey(const Key('add-photo')), findsOneWidget);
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

    testWidgets('a stored photo shows as it was framed (M6)', (tester) async {
      final repo = _FakeDogRepository([
        _dog()
      ], [
        const DogPhotoDoc(
            id: 'p1',
            type: 'body',
            uploadedBy: 'alice',
            storagePath: 'dogs/d1/p1.jpg',
            frame: KeyFrame(x: 0.1, y: 0.1, w: 0.5, h: 0.5)),
      ]);
      final asked = <String>[];
      await pump(
          tester,
          _app(null, viewerUid: 'bob', repo: repo, photoBytes: (doc) async {
            asked.add(doc.id);
            return img.encodeJpg(img.Image(width: 80, height: 60));
          }));
      await tester.pumpAndSettle();
      expect(asked, ['p1']);
      expect(find.byType(FramedPhoto), findsWidgets);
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

      await openEdit(tester);

      // The key photo: framed again, and its hero with it.
      await openPhoto(tester, 'p1');
      expect(find.byKey(const Key('photo-make-key')), findsNothing);
      await tester.tap(find.byKey(const Key('photo-frame')));
      await tester.pumpAndSettle();
      expect(find.text('Frame the photo'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(repo.keyPhotos.single.$2, 'p1');

      // Another photo: framed on its own, the key photo unchanged.
      await act(tester, 'p2', 'photo-frame');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      final (_, framedId, framed) = repo.photoFrames.single;
      expect(framedId, 'p2');
      // A portrait photo gets a 3:4 frame: here the whole photo.
      expect(framed.w, closeTo(1, 1e-6));
      expect(framed.h, closeTo(1, 1e-6));
      expect(repo.keyPhotos, hasLength(1));

      // Making it the key photo is a separate step, no framer.
      await act(tester, 'p2', 'photo-make-key');
      expect(find.text('Frame the photo'), findsNothing);
      final (dogId, photoId, frame) = repo.keyPhotos.last;
      expect((dogId, photoId), ('d1', 'p2'));
      expect(frame.w, closeTo(1, 1e-6));
      expect(frame.h, closeTo(1, 1e-6));
    });

    testWidgets('a Storage-backed non-key photo offers Frame (T9)',
        (tester) async {
      final repo = _FakeDogRepository([
        _dog()
      ], [
        const DogPhotoDoc(
            id: 'p1',
            type: 'body',
            uploadedBy: 'alice',
            storagePath: 'dogs/d1/photos/p1.jpg',
            // Framed, so the gallery takes the bytes and never asks Storage.
            frame: KeyFrame(x: 0, y: 0, w: 1, h: 1)),
        const DogPhotoDoc(
            id: 'p2',
            type: 'body',
            uploadedBy: 'alice',
            storagePath: 'dogs/d1/photos/p2.jpg',
            frame: KeyFrame(x: 0, y: 0, w: 1, h: 1)),
      ]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice',
              repo: repo,
              photoBytes: (_) async =>
                  img.encodeJpg(img.Image(width: 30, height: 40))));

      await openEdit(tester);
      await openPhoto(tester, 'p2');
      expect(find.byKey(const Key('photo-frame')), findsOneWidget);
    });

    // sb26: the owner adds and removes photos of a registered dog.
    group('add and remove photos', () {
      String jpeg(int w, int h) =>
          base64Encode(img.encodeJpg(img.Image(width: w, height: h)));
      _FakeDogRepository withPhotos(int n) => _FakeDogRepository([
            _dog()
          ], [
            for (var i = 0; i < n; i++)
              DogPhotoDoc(
                  id: 'p$i',
                  type: 'body',
                  uploadedBy: 'alice',
                  inlineData: jpeg(40, 30)),
          ]);
      final remove = find.byKey(const Key('remove-photo'));
      final add = find.byKey(const Key('add-photo'));
      // Each a different photo: the editor leaves out one already there (M9).
      var shade = 0;
      Uint8List picture() => img.encodeJpg(img.Image(width: 64, height: 48)
        ..clear(img.ColorRgb8(++shade % 256, 0, 0)));

      setUp(() => SharedPreferences.setMockInitialValues({}));

      testWidgets('the dog page has no photo buttons, for anyone',
          (tester) async {
        for (final viewer in ['bob', 'alice']) {
          await pump(
              tester, _app(null, viewerUid: viewer, repo: withPhotos(3)));
          expect(add, findsNothing);
          expect(remove, findsNothing);
          expect(find.text('Frame'), findsNothing);
          expect(find.text('Make key'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('a visitor can report the photo on screen', (tester) async {
        await pump(tester, _app(null, viewerUid: 'bob', repo: withPhotos(3)));
        expect(find.byKey(const Key('report-photo')), findsOneWidget);
      });

      testWidgets('the owner cannot report their own photo', (tester) async {
        await pump(tester, _app(null, viewerUid: 'alice', repo: withPhotos(3)));
        expect(find.byKey(const Key('report-photo')), findsNothing);
      });

      testWidgets('the Edit sheet shows the photos, the key one marked',
          (tester) async {
        await pump(tester, _app(null, viewerUid: 'alice', repo: withPhotos(3)));
        await openEdit(tester);
        expect(add, findsOneWidget);
        for (final id in ['p0', 'p1', 'p2']) {
          expect(find.byKey(Key('edit-photo-$id')), findsOneWidget);
        }
        expect(find.text('KEY'), findsOneWidget);
      });

      testWidgets('every control in the Edit sheet has a name of its own',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await pump(tester, _app(null, viewerUid: 'alice', repo: withPhotos(3)));
        await openEdit(tester);
        expect(badNames(tester), isEmpty, reason: 'the top');
        await tester.drag(find.text('Sex'), const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(badNames(tester), isEmpty, reason: 'further down');
        semantics.dispose();
      });

      testWidgets('remove asks first; Cancel keeps it, Remove deletes it',
          (tester) async {
        final repo = withPhotos(3);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);

        await act(tester, 'p1', 'remove-photo');
        expect(find.text('Remove this photo?'), findsOneWidget);
        expect(find.textContaining('scans'), findsNothing); // matching is off
        expect(find.textContaining('becomes the key photo'), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(repo.log, isEmpty);

        await act(tester, 'p1', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(repo.log, ['delete:p1']);
        expect(find.text('Photo removed.'), findsOneWidget);
        expect(find.byKey(const Key('edit-photo-p1')), findsNothing,
            reason: 'gone at once, before the photo list catches up');
      });

      testWidgets('a photo with no inline copy (Supabase) can become the key',
          (tester) async {
        final repo = _FakeDogRepository([
          _dog()
        ], [
          for (var i = 0; i < 3; i++)
            DogPhotoDoc(
                id: 'p$i',
                type: 'body',
                uploadedBy: 'alice'),
        ]);
        final asked = <String>[];
        await pump(
            tester,
            _app(null, viewerUid: 'alice', repo: repo, photoBytes: (doc) async {
              asked.add(doc.id);
              return picture();
            }));
        await openEdit(tester);
        await act(tester, 'p0', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(asked, ['p1']);
        expect(repo.log, ['key:p1', 'delete:p0']);
      });

      testWidgets('a dog keeps $kMinDogPhotos photos: no dialog, nothing deleted',
          (tester) async {
        final repo = withPhotos(kMinDogPhotos);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p1', 'remove-photo');
        expect(find.text('Remove this photo?'), findsNothing);
        expect(find.textContaining('needs at least $kMinDogPhotos photos'),
            findsOneWidget);
        expect(repo.log, isEmpty);
      });

      testWidgets('removing the key photo makes the next one the key first',
          (tester) async {
        final repo = withPhotos(3);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p0', 'remove-photo');
        expect(find.textContaining('The next photo becomes the key photo'),
            findsOneWidget);
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(repo.log, ['key:p1', 'delete:p0']);
      });

      testWidgets('a refusal from the service says why', (tester) async {
        final repo = withPhotos(3)
          ..deleteFails = const PhotoKeptException(PhotoKeptReason.tooFewPhotos);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p2', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(find.textContaining('needs at least $kMinDogPhotos photos'),
            findsOneWidget);
        expect(find.text('Photo removed.'), findsNothing);
      });

      testWidgets('Add photo: camera or library; the library gets the room left',
          (tester) async {
        final repo = withPhotos(2);
        final limits = <int>[];
        final shot = picture();
        final sources = <ImageSource>[];
        await pump(
            tester,
            _app(null,
                viewerUid: 'alice',
                repo: repo,
                galleryPick: (limit) {
                  limits.add(limit);
                  return Stream.fromIterable([picture(), picture()]);
                },
                capture: (source) async {
                  sources.add(source);
                  return shot;
                }));

        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.text('Take a photo'), findsOneWidget);
        await tester.tap(find.text('Choose from library'));
        await tester.pumpAndSettle();
        expect(limits, [kMaxDogPhotos - 2]);
        // One upload per photo, each its own tile (sb31).
        expect(repo.log, ['add:1', 'add:1']);
        expect(find.byKey(const Key('upload-0')), findsOneWidget);
        expect(find.byKey(const Key('upload-1')), findsOneWidget);

        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(sources, [ImageSource.camera]);
        expect(repo.log, ['add:1', 'add:1', 'add:1']);
        expect(repo.added.last.single, same(shot));
      });

      testWidgets('a photo the phone flags is asked about, as in the wizard',
          (tester) async {
        final repo = withPhotos(2);
        final vision =
            FakeDogVision(const DogCheck(verdict: DogVerdict.noDog));
        await pump(
            tester,
            _app(null,
                viewerUid: 'alice',
                repo: repo,
                vision: vision,
                capture: (_) async => picture()));

        // The new tile spins while the dialog asks, so nothing settles: frames.
        Future<void> frames() async {
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await frames();
        expect(find.text('Add this photo?'), findsOneWidget);
        expect(find.textContaining('NO DOG?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(repo.log, isEmpty);

        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await frames();
        await tester.tap(find.text('Add anyway'));
        await tester.pumpAndSettle();
        expect(repo.log, ['add:1']);
      });

      // sb31: no silent gap after a tap in the Edit sheet.
      Finder spinnerIn(String key) => find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(CircularProgressIndicator));
      Future<void> frames(WidgetTester tester) async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      testWidgets('before the photos arrive, each slot has a placeholder (sb31)',
          (tester) async {
        final repo = withPhotos(3);
        final list = StreamController<List<DogPhotoDoc>>.broadcast();
        addTearDown(list.close);
        repo.photoStream = list.stream;
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        for (var i = 0; i < kMinDogPhotos; i++) {
          expect(find.byKey(Key('edit-photo-loading-$i')), findsOneWidget);
        }
        list.add(repo.photos);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('edit-photo-loading-0')), findsNothing);
        for (final id in ['p0', 'p1', 'p2']) {
          expect(find.byKey(Key('edit-photo-$id')), findsOneWidget);
        }
      });

      testWidgets('a new photo shows at once with progress, then as a photo (sb31)',
          (tester) async {
        final repo = withPhotos(2)..addGate = Completer<void>();
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await frames(tester);
        expect(find.byKey(const Key('upload-0')), findsOneWidget);
        expect(spinnerIn('upload-0'), findsOneWidget);
        expect(repo.log, ['add:1']);

        repo.addGate!.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upload-0')), findsOneWidget);
        expect(spinnerIn('upload-0'), findsNothing);
        expect(find.byKey(const Key('upload-retry-0')), findsNothing);
      });

      testWidgets('held for review after the Edit sheet closed: still said (L12)',
          (tester) async {
        final repo = withPhotos(2)
          ..addGate = Completer<void>()
          ..addHeld = 1;
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await frames(tester);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(DogPhotoEditor), findsNothing);

        repo.addGate!.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('waiting for a quick review'), findsOneWidget);
      });

      testWidgets('a photo that fails to upload stays, with Retry (sb31)',
          (tester) async {
        final repo = withPhotos(2)..addFails = Exception('offline');
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upload-retry-0')), findsOneWidget);
        expect(find.textContaining("didn't upload"), findsOneWidget);
        // A near miss on the x sends the photo again: the whole corner is
        // its target, short of Retry in the middle (sb47).
        final drop = tester.getRect(find.byKey(const Key('upload-discard-0')));
        expect(drop.shortestSide, greaterThanOrEqualTo(28));
        expect(
            drop.overlaps(tester.getRect(find.descendant(
                of: find.byKey(const Key('upload-retry-0')),
                matching: find.byType(Icon)))),
            isFalse);

        repo.addFails = null;
        await tester.tap(find.byKey(const Key('upload-retry-0')));
        await tester.pumpAndSettle();
        expect(repo.log, ['add:1', 'add:1']);
        expect(find.byKey(const Key('upload-retry-0')), findsNothing);
        expect(find.byKey(const Key('upload-0')), findsOneWidget);
        expect(find.textContaining("didn't upload"), findsNothing);
      });

      testWidgets('a refused photo can only be dropped, not retried (sb31)',
          (tester) async {
        final repo = withPhotos(2)..addFails = const PhotoTooLargeException();
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upload-retry-0')), findsNothing);
        expect(find.textContaining('too large'), findsOneWidget);
        await tester.tap(find.byKey(const Key('upload-remove-0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upload-0')), findsNothing);
        expect(repo.log, ['add:1']);
      });

      testWidgets('a photo being removed dims with a spinner; a failure puts '
          'it back (sb31)', (tester) async {
        final repo = withPhotos(3)..deleteGate = Completer<void>();
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p1', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await frames(tester);
        expect(spinnerIn('edit-photo-p1'), findsOneWidget);

        repo.deleteFails = Exception('offline');
        repo.deleteGate!.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('edit-photo-p1')), findsOneWidget);
        expect(spinnerIn('edit-photo-p1'), findsNothing);
        expect(find.text("That didn't save. Try again."), findsOneWidget);
        expect(find.text('Photo removed.'), findsNothing);
      });

      testWidgets('a new key photo moves to the front at once (sb31)',
          (tester) async {
        final repo = withPhotos(3);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p2', 'photo-make-key');
        expect(repo.log, ['key:p2']);
        double x(String id) => tester.getTopLeft(find.byKey(Key('edit-photo-$id'))).dx;
        expect(x('p2'), lessThan(x('p0')));
      });

      testWidgets('at $kMaxDogPhotos photos Add photo says so and opens nothing',
          (tester) async {
        final repo = withPhotos(kMaxDogPhotos);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.text('Take a photo'), findsNothing);
        expect(find.textContaining('at most $kMaxDogPhotos photos'), findsOneWidget);
        expect(repo.log, isEmpty);
      });

      testWidgets('removing the key photo when the removal fails: the key '
          'moved, and it says so (L10)', (tester) async {
        final repo = withPhotos(3)..deleteFails = Exception('offline');
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p0', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(repo.log, ['key:p1']);
        expect(find.textContaining('is the key photo now, but this one'),
            findsOneWidget);
        expect(find.text("That didn't save. Try again."), findsNothing);
        expect(find.byKey(const Key('edit-photo-p0')), findsOneWidget);
      });

      testWidgets('the key moved but the server kept the photo: it says why, '
          'not "try again"', (tester) async {
        final repo = withPhotos(3)
          ..deleteFails = const PhotoKeptException(PhotoKeptReason.tooFewPhotos);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await act(tester, 'p0', 'remove-photo');
        await tester.tap(find.byKey(const Key('remove-photo-confirm')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Add one before you remove one'),
            findsOneWidget);
        expect(find.textContaining('Try removing it again'), findsNothing);
      });

      testWidgets('a dog with all its photos: the cap says so, no Retry (H14)',
          (tester) async {
        final repo = withPhotos(2)
          ..addFails =
              const PostgrestException(message: 'too many photos', code: 'P0429');
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('upload-retry-0')), findsNothing);
        expect(find.textContaining('all the photos it can have'), findsOneWidget);
        expect(find.textContaining("didn't upload"), findsNothing);
      });

      testWidgets('a retried photo is sent under the id it had (L9)',
          (tester) async {
        final repo = withPhotos(2)..addFails = Exception('reply lost');
        await pump(tester,
            _app(null, viewerUid: 'alice', repo: repo, capture: (_) async => picture()));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        repo.addFails = null;
        await tester.tap(find.byKey(const Key('upload-retry-0')));
        await tester.pumpAndSettle();
        expect(repo.addIds, hasLength(2));
        expect(repo.addIds[0], hasLength(1));
        expect(repo.addIds[1], repo.addIds[0]);
      });

      testWidgets('camera turned off for Snoutbook: it says so (M7)',
          (tester) async {
        final repo = withPhotos(2);
        await pump(
            tester,
            _app(null,
                viewerUid: 'alice',
                repo: repo,
                capture: (_) async =>
                    throw PlatformException(code: 'camera_access_denied')));
        await openEdit(tester);
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(find.textContaining('can’t use the camera'), findsOneWidget);
        expect(repo.log, isEmpty);
      });

      testWidgets('the same photo picked again while it uploads goes once (M9)',
          (tester) async {
        final repo = withPhotos(2)..addGate = Completer<void>();
        final shot = picture();
        await pump(
            tester,
            _app(null,
                viewerUid: 'alice',
                repo: repo,
                capture: (_) async => Uint8List.fromList(shot)));
        await openEdit(tester);
        for (var i = 0; i < 2; i++) {
          await tester.tap(add);
          await frames(tester);
          await tester.tap(find.text('Take a photo'));
          await frames(tester);
        }
        expect(find.byKey(const Key('upload-0')), findsOneWidget);
        expect(find.byKey(const Key('upload-1')), findsNothing);
        expect(find.textContaining('already here'), findsOneWidget);
        repo.addGate!.complete();
        await tester.pumpAndSettle();
        expect(repo.log, ['add:1']);
      });

      testWidgets('a Save the server refuses says why inside the sheet (M5, H4)',
          (tester) async {
        final repo = withPhotos(3)
          ..updateFails = const PostgrestException(
              message: 'new row for relation "dogs" violates check constraint',
              code: '23514');
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await openEdit(tester);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('edit-error')), findsOneWidget);
        expect(find.textContaining('Shorten'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
      });

      for (final field in ['Name *', 'Notes']) {
        testWidgets('Edit refuses a slur in $field and keeps the sheet open',
            (tester) async {
          final repo = withPhotos(3);
          await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
          await openEdit(tester);
          final box = find.widgetWithText(TextFormField, field);
          await tester.ensureVisible(box);
          await tester.enterText(box, 'what a b1tch');
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Save'));
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(repo.edits, isEmpty);
          expect(find.text(kDogWordsMessage), findsOneWidget);

          await tester.ensureVisible(box);
          await tester.enterText(box, 'Moti');
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Save'));
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(repo.edits, hasLength(1));
        });
      }

      // Swiped away before the server answered.
      Future<void> closeWhileSaving(WidgetTester tester) async {
        await openEdit(tester);
        await tester.tap(find.text('Save'));
        await frames(tester);
        await tester.binding.handlePopRoute();
        await frames(tester);
        expect(find.byType(DogPhotoEditor), findsNothing);
      }

      testWidgets('closed while it saves: the page shows the change (sb49)',
          (tester) async {
        final repo = withPhotos(3)..updateGate = Completer<void>();
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await closeWhileSaving(tester);
        repo._dogs[0] = _dog(name: 'Bruno the Second');
        repo.updateGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('Bruno the Second'), findsOneWidget);
      });

      testWidgets('closed while it saves: a Save that fails still says so '
          '(sb49)', (tester) async {
        final repo = withPhotos(3)
          ..updateGate = Completer<void>()
          ..updateFails = Exception('offline');
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        await closeWhileSaving(tester);
        repo.updateGate!.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('didn’t save'), findsOneWidget);
      });

      // The pin carries the dog's name, kind, place and key photo, and the
      // Map tab keeps what it loaded for ten minutes.
      PinCache loadedMap(WidgetTester tester) => ProviderScope.containerOf(
              tester.element(find.byType(DogProfileScreen)))
          .read(pinCacheProvider)
        ..put('tdr1v', const [], DateTime.now());

      testWidgets('the map asks again after Save (sb49)', (tester) async {
        await pump(
            tester, _app(null, viewerUid: 'alice', repo: withPhotos(3)));
        final map = loadedMap(tester);
        await openEdit(tester);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(map.toLoad(['tdr1v'], DateTime.now()), ['tdr1v']);
      });

      testWidgets('the map asks again after a new key photo (sb49)',
          (tester) async {
        final repo = withPhotos(3);
        await pump(tester, _app(null, viewerUid: 'alice', repo: repo));
        final map = loadedMap(tester);
        await openEdit(tester);
        await act(tester, 'p2', 'photo-make-key');
        expect(repo.log, ['key:p2']);
        expect(map.toLoad(['tdr1v'], DateTime.now()), ['tdr1v']);
      });
    });

    // R9-6: a dog's photos show they swipe, without words.
    group('photo swipe cues', () {
      String jpeg(int w, int h) =>
          base64Encode(img.encodeJpg(img.Image(width: w, height: h)));
      _FakeDogRepository withPhotos(int n) => _FakeDogRepository([
            _dog()
          ], [
            for (var i = 0; i < n; i++)
              DogPhotoDoc(
                  id: 'p$i',
                  type: 'body',
                  uploadedBy: 'alice',
                  inlineData: i.isEven ? jpeg(40, 30) : jpeg(30, 40)),
          ]);
      final photos = find.byKey(const Key('dog-photos'));
      PageController pages(WidgetTester tester) =>
          tester.widget<PageView>(photos).controller!;
      // The furthest the gallery moves by itself over three seconds.
      Future<double> furthestOnItsOwn(WidgetTester tester) async {
        var most = 0.0;
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          if (photos.evaluate().isEmpty) continue;
          final c = pages(tester);
          if (c.hasClients && c.offset > most) most = c.offset;
        }
        return most;
      }

      Future<void> open(WidgetTester tester, Widget app) async {
        tester.view.physicalSize = const Size(390, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(app);
      }

      setUp(() => SharedPreferences.setMockInitialValues({}));

      testWidgets('one photo: no dots, no count, no peek, no nudge',
          (tester) async {
        await open(tester, _app(null, viewerUid: 'alice', repo: withPhotos(1)));
        expect(await furthestOnItsOwn(tester), 0);
        await tester.pumpAndSettle();
        expect(photos, findsOneWidget);
        expect(pages(tester).viewportFraction, 1);
        expect(find.byKey(const Key('photo-cues')), findsNothing);
        expect(find.byKey(const Key('photo-count')), findsNothing);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(SwipeHint.key), isNull,
            reason: 'the one nudge is kept for a dog that has more');
      });

      testWidgets('the peeking print is no nameless button (sb47)',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, _app(null, viewerUid: 'alice', repo: withPhotos(2)));
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      });

      testWidgets('two photos: the next print peeks, dots and 1/2',
          (tester) async {
        await open(tester, _app(null, viewerUid: 'alice', repo: withPhotos(2)));
        await tester.pumpAndSettle();
        expect(find.text('1/2'), findsOneWidget);
        expect(find.byKey(const Key('photo-dot-0')), findsOneWidget);
        expect(find.byKey(const Key('photo-dot-1')), findsOneWidget);
        expect(find.byKey(const Key('photo-dot-2')), findsNothing);
        expect(pages(tester).viewportFraction, lessThan(1));
        // The second print starts inside the screen's right edge.
        final next = tester.getRect(find.byType(TapedPhoto).at(1));
        expect(next.left, lessThan(390 - 20));
        expect(next.left, greaterThan(390 / 2));
        final cues = tester
            .getSemantics(find.byKey(const Key('photo-cues')))
            .getSemanticsData();
        expect(cues.label, 'Photo 1 of 2');
        expect(cues.hint, 'Swipe for more photos');
        expect(cues.hasAction(SemanticsAction.increase), isTrue);
        expect(cues.hasAction(SemanticsAction.decrease), isFalse);

        // A dot takes you to its photo.
        await tester.tap(find.byKey(const Key('photo-dot-1')));
        await tester.pumpAndSettle();
        expect(find.text('2/2'), findsOneWidget);
        // So does a tap on the print peeking back from the left.
        final prev = tester.getRect(find.byType(TapedPhoto).first);
        expect(prev.right, greaterThan(20), reason: 'it peeks from the left');
        await tester.tapAt(Offset(prev.right - 20, prev.center.dy));
        await tester.pumpAndSettle();
        expect(find.text('1/2'), findsOneWidget);
      });

      testWidgets('five photos: five dots, and the count follows the swipe',
          (tester) async {
        await open(tester, _app(null, viewerUid: 'bob', repo: withPhotos(5)));
        await tester.pumpAndSettle();
        expect(find.text('1/5'), findsOneWidget);
        expect(find.byKey(const Key('photo-dot-4')), findsOneWidget);
        await tester.drag(photos, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(find.text('2/5'), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          await tester.drag(photos, const Offset(-200, 0));
          await tester.pumpAndSettle();
        }
        expect(find.text('5/5'), findsOneWidget,
            reason: 'the last page stops there');
        // The cues fit the narrow screen.
        expect(tester.takeException(), isNull);
      });

      testWidgets('the nudge slides the print and back, once per install',
          (tester) async {
        await open(tester, _app(null, viewerUid: 'bob', repo: withPhotos(2)));
        expect(await furthestOnItsOwn(tester), greaterThan(10));
        await tester.pumpAndSettle();
        expect(pages(tester).offset, 0, reason: 'and back');
        expect(find.text('1/2'), findsOneWidget);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(SwipeHint.key), isTrue);

        // Another dog, another day: no nudge.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
            _app(null, viewerUid: 'bob', repo: withPhotos(3)));
        expect(await furthestOnItsOwn(tester), 0);
      });

      testWidgets('a swipe before the nudge cancels it', (tester) async {
        await open(tester, _app(null, viewerUid: 'bob', repo: withPhotos(3)));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.drag(photos, const Offset(-200, 0));
        await tester.pumpAndSettle();
        expect(find.text('2/3'), findsOneWidget);
        final settled = pages(tester).offset;
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(pages(tester).offset, settled);
      });

      testWidgets('Reduce Motion: no nudge; the dots and count stay',
          (tester) async {
        await open(
            tester,
            _app(null,
                viewerUid: 'bob', repo: withPhotos(2), reduceMotion: true));
        expect(await furthestOnItsOwn(tester), 0);
        await tester.pumpAndSettle();
        expect(find.text('1/2'), findsOneWidget);
        expect(find.byKey(const Key('photo-dot-1')), findsOneWidget);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(SwipeHint.key), isNull,
            reason: 'still owed if Reduce Motion is turned off');
      });

      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('the dots are pencil ink on the ${mode.name} page',
            (tester) async {
          await open(
              tester,
              _app(null,
                  viewerUid: 'bob', repo: withPhotos(2), themeMode: mode));
          await tester.pumpAndSettle();
          final t = tester.element(find.byKey(const Key('photo-cues'))).snout;
          PencilPainter dot(int i) => tester
              .widget<CustomPaint>(find.descendant(
                  of: find.byKey(Key('photo-dot-$i')),
                  matching: find.byType(CustomPaint)))
              .painter! as PencilPainter;
          // The page you are on: an ink loop filled with ink.
          expect(dot(0).color, t.ink);
          expect(dot(0).fill, t.ink);
          expect(dot(0).shape, PencilShape.stadium);
          // The others: a single muted ring, empty.
          expect(dot(1).color, t.inkMuted);
          expect(dot(1).fill, isNull);
          expect(dot(1).shape, PencilShape.circle);
          // Each dot keeps its own seeded wobble.
          expect(dot(0).seed, isNot(dot(1).seed));
          // A 44 pt tall target.
          expect(tester.getSize(find.byKey(const Key('photo-dot-1'))).height,
              44);
          expect(
              tester.widget<Text>(find.byKey(const Key('photo-count'))).style?.color,
              t.inkMuted);
        });
      }
    });

    testWidgets('a dog with registeredBy removed shows "a neighbor" (AC5)',
        (tester) async {
      await pump(tester, _app(
        _dog(registeredBy: ''),
        viewerUid: 'bob',
      ));

      expect(find.textContaining('Registered by a neighbor'), findsOneWidget);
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

  // Round 3 (ADR-0030): the owner archives a dog (hidden from everyone
  // else, kept in their Archive, restore any time) or deletes it for good
  // after typing its name.
  group('archive and delete a dog', () {
    Future<void> pump(WidgetTester tester, Widget w) async {
      tester.view.physicalSize = const Size(810, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
    }

    Future<void> openMenuItem(WidgetTester tester, String item) async {
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));

    testWidgets('the owner finds Archive and Delete in the app bar menu',
        (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'alice'));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('a visitor gets neither, only the report menu', (tester) async {
      await pump(tester, _app(_dog(), viewerUid: 'bob'));
      expect(find.byTooltip('Options for Bruno'), findsNothing);
    });

    testWidgets('the archive confirm says what happens now and that it is kept',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Archive');

      expect(find.text('Archive Bruno?'), findsOneWidget);
      for (final label in ['RIGHT AWAY', 'KEPT']) {
        expect(
            find.descendant(
                of: find.byType(AlertDialog), matching: find.text(label)),
            findsOneWidget,
            reason: label);
      }
      expect(find.textContaining('Hidden from everyone else'), findsOneWidget);
      expect(find.textContaining('Restore Bruno any time'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.archived, isEmpty);
    });

    testWidgets('confirming archives the dog, and Undo restores it',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Archive');
      await tester.tap(find.text('Archive Bruno'));
      await tester.pumpAndSettle();
      expect(repo.archived, ['d1']);
      expect(find.text('Bruno was archived.'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d1']);
    });

    // Seen on a simulator (sb51): "Moti was archived. Undo" stayed for good,
    // also after Moti was deleted, and no later message was ever shown.
    testWidgets('"was archived" goes away by itself', (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Archive');
      await tester.tap(find.text('Archive Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Bruno was archived.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Bruno was archived.'), findsNothing);
    });

    testWidgets('with VoiceOver on, "was archived" waits for its Undo to be found',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Archive');
      await tester.tap(find.text('Archive Bruno'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d1']);
    });

    testWidgets('an archived dog: the owner can restore it, nobody can comment',
        (tester) async {
      final dog = _dog(status: 'archived', archivedAt: twoDaysAgo);
      final repo = _FakeDogRepository([dog]);
      await pump(tester, _app(dog, viewerUid: 'alice', repo: repo));
      expect(find.text('ARCHIVED'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Add a comment'), findsNothing);

      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsNothing);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Restore dog'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d1']);
      expect(find.textContaining('Bruno is back'), findsOneWidget);
      // Its pin was only hidden: nothing to put on the map again (sb49).
      expect(find.textContaining('Put them on the map'), findsNothing);
    });

    // Archiving keeps the pin since 11 December; before, it was deleted.
    final pin = MapPin(
      dogId: 'd1',
      cell: 'tdr1wxyz',
      kind: DogKind.street,
      name: 'Bruno',
      seenAt: DateTime.now(),
    );
    for (final (what, read, words) in [
      ('its pin', () async => pin, 'Bruno is back, and on the map again.'),
      (
        'no pin left',
        () async => null,
        'Bruno is back. You can put them on the map from their page.'
      ),
      (
        'a pin that can’t be read',
        () async => throw Exception('offline'),
        'Bruno is back.'
      ),
    ]) {
      testWidgets('restored with $what: the message says so (sb49)',
          (tester) async {
        final dog = _dog(status: 'archived', archivedAt: twoDaysAgo);
        await pump(
            tester,
            _app(dog,
                viewerUid: 'alice',
                repo: _FakeDogRepository([dog]),
                pins: _Pins(read)));
        await openMenuItem(tester, 'Restore dog');
        expect(find.text(words), findsOneWidget);
      });
    }

    testWidgets('a dog archived long ago can still be restored (no 30-day limit)',
        (tester) async {
      final dog = _dog(
          status: 'archived',
          archivedAt: DateTime.now().subtract(const Duration(days: 400)));
      final repo = _FakeDogRepository([dog]);
      await pump(tester, _app(dog, viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Restore dog');
      expect(repo.restored, ['d1']);
    });

    testWidgets('deleting from a row that goes with the dog: no error (L21)',
        (tester) async {
      final shown = ValueNotifier(true);
      final repo = _FakeDogRepository([_dog()])
        ..deleteDogGate = Completer<void>()
        ..onDelete = () => shown.value = false;
      await pump(
          tester,
          _app(_dog(),
              viewerUid: 'alice',
              repo: repo,
              home: Scaffold(
                body: ValueListenableBuilder<bool>(
                  valueListenable: shown,
                  builder: (_, on, _) => on
                      ? OwnerDogMenu(dog: _dog())
                      : const SizedBox.shrink(),
                ),
              )));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Type Bruno to confirm'), 'Bruno');
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Delete for good'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(OwnerDogMenu), findsNothing);

      repo.deleteDogGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Bruno was deleted.'), findsOneWidget);
    });

    testWidgets('delete stays off until the name is typed, then deletes',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Delete');

      expect(find.text('Delete Bruno for good?'), findsOneWidget);
      for (final label in ['GONE AT ONCE', 'NO UNDO']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      final button = find.widgetWithText(TextButton, 'Delete for good');
      expect(tester.widget<TextButton>(button).onPressed, isNull);

      final field = find.widgetWithText(TextField, 'Type Bruno to confirm');
      await tester.enterText(field, 'Brun');
      await tester.pump();
      expect(tester.widget<TextButton>(button).onPressed, isNull);

      await tester.enterText(field, ' bruno ');
      await tester.pump();
      expect(tester.widget<TextButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(repo.deleted, ['d1']);
      expect(repo.archived, isEmpty);
      expect(find.text('Bruno was deleted.'), findsOneWidget);
    });

    testWidgets('cancelling the delete deletes nothing', (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(tester, _app(_dog(), viewerUid: 'alice', repo: repo));
      await openMenuItem(tester, 'Delete');
      await tester.enterText(
          find.widgetWithText(TextField, 'Type Bruno to confirm'), 'Bruno');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.deleted, isEmpty);
    });

    test('a dog with no name is deleted by typing DELETE', () {
      expect(DeleteDogDialog.phraseFor(_dog(name: '  ')), 'DELETE');
      expect(DeleteDogDialog.phraseFor(_dog(name: 'Bruno ')), 'Bruno');
    });

    testWidgets('My Dogs lists archived dogs at the bottom, with Restore',
        (tester) async {
      final gone = _dog(
          id: 'd2', name: 'Kaalu', status: 'archived', archivedAt: twoDaysAgo);
      final repo = _FakeDogRepository([_dog(), gone]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice', repo: repo, home: const MyDogsScreen()));

      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('ARCHIVE'), findsOneWidget);
      expect(find.text('Kaalu'), findsOneWidget);
      expect(find.textContaining('Archived '), findsOneWidget);
      // The active row comes first.
      expect(tester.getTopLeft(find.text('Bruno')).dy,
          lessThan(tester.getTopLeft(find.text('ARCHIVE')).dy));

      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      expect(repo.restored, ['d2']);
    });

    testWidgets('My Dogs: a row is a button, the archive has a heading (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final gone = _dog(
          id: 'd2', name: 'Kaalu', status: 'archived', archivedAt: twoDaysAgo);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice',
              repo: _FakeDogRepository([_dog(), gone]),
              home: const MyDogsScreen()));
      expect(unmarkedButtons(tester), isEmpty);
      expect(headings(tester), contains('ARCHIVE'));
      expect(spoken(tester),
          containsAllInOrder(['ARCHIVE', 'Only you can see these.']));
      semantics.dispose();
    });

    testWidgets('My Dogs: the ⋯ menu offers Edit, which opens the edit sheet',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice', repo: repo, home: const MyDogsScreen()));
      await tester.tap(find.byTooltip('Options for Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Bruno'), findsOneWidget);
    });

    testWidgets('My Dogs: swipe left on a row opens the archive confirm',
        (tester) async {
      final repo = _FakeDogRepository([_dog()]);
      await pump(
          tester,
          _app(null,
              viewerUid: 'alice', repo: repo, home: const MyDogsScreen()));
      await tester.drag(find.text('Bruno'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Archive Bruno?'), findsOneWidget);
      await tester.tap(find.text('Archive Bruno'));
      await tester.pumpAndSettle();
      expect(repo.archived, ['d1']);
    });

    for (final (title, dialog) in [
      ('Archive Bruno?', ArchiveDogDialog(dog: _dog())),
      ('Delete Bruno for good?', DeleteDogDialog(dog: _dog())),
    ]) {
      testWidgets('"$title" is a heading (sb52)', (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(MaterialApp(
            theme: buildLightTheme(), home: Scaffold(body: dialog)));
        await tester.pumpAndSettle();
        expect(headings(tester), [title]);
        semantics.dispose();
      });
    }

    for (final (label, dialog) in [
      ('archive', ArchiveDogDialog(dog: _dog())),
      ('delete', DeleteDogDialog(dog: _dog())),
    ]) {
      testWidgets('the $label confirm holds at 1.5x Dynamic Type',
          (tester) async {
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
          home: Scaffold(body: dialog),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
