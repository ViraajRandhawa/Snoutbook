import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/motion/springs.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/core/legal/legal_links.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/presentation/create_account_screen.dart';
import 'package:pawid/features/map/application/my_position.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';
import 'package:pawid/features/near_you/presentation/near_you_screen.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/register/presentation/register_screen.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';
import 'package:pawid/features/board/presentation/you_screen.dart';
import 'package:pawid/features/settings/presentation/settings_screen.dart';
import 'package:pawid/features/shell/presentation/policy_notice_card.dart'
    show kPolicyNoticeTitle;
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/core/router/app_router.dart';
import 'package:pawid/core/theme/snout_tokens.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/auth/application/email_otp_signup.dart';
import 'package:pawid/features/auth/application/signed_out.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart';
import 'package:pawid/features/shell/presentation/shell_menu.dart';
import 'package:pawid/main.dart';
import 'package:pawid/features/welcome/application/intro_seen.dart';
import 'package:pawid/features/welcome/presentation/welcome_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_board_repository.dart';
import 'fakes/fake_comments_repository.dart';
import 'fakes/fake_confirmation_repository.dart';

// ADR-0016 confirmation evidence, extended through F-002: the whole app is
// driven through providers, so overriding the auth + dog + user repositories
// with fakes exercises real screens WITHOUT Firebase.

class _FakeDogRepository implements DogRepository {
  _FakeDogRepository(this._dogs);
  final List<Dog> _dogs;

  /// Drafts submitted through the wizard, for assertions.
  final List<DogDraft> registered = [];

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      Stream.value(_dogs.where((d) => d.registeredBy == uid).toList());

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
    PhotoSaved? onPhotoSaved,
  }) async {
    registered.add(draft);
    return 'new-id';
  }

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
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {}

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}

  @override
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy, List<String>? photoIds}) async => 0;
  @override
  Future<void> deletePhoto(String dogId, String photoId) async {}

  @override
  Future<void> setKeyPhoto(String dogId,
      {required String photoId,
      required Uint8List photo,
      required KeyFrame frame}) async {}
  @override
  Future<void> setPhotoFrame(String dogId,
      {required String photoId, required KeyFrame frame}) async {}
  @override
  Future<void> archiveDog(String dogId) async {}
  @override
  Future<void> restoreDog(String dogId) async {}
  @override
  Future<bool> deleteDog(String dogId) async => false;
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);
}

/// Records `ensureProfile` calls so tests can assert the `users/{uid}`
/// lifecycle (F002-T2) without Firestore.
class _RecordingUserRepository implements UserRepository {
  final List<AppUser> ensured = [];

  @override
  Future<void> ensureProfile(AppUser user) async => ensured.add(user);

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

/// The 18+ record (launch-compliance row 21). Everyone is confirmed unless a
/// test says otherwise, so the other tests start past the gate.
class _FakeAgeRepository implements AgeConfirmationRepository {
  _FakeAgeRepository({this.confirmedByDefault = true});
  final bool confirmedByDefault;
  final Set<String> confirmed = {};

  @override
  Future<bool> hasConfirmed(String uid) async =>
      confirmedByDefault || confirmed.contains(uid);

  @override
  Future<void> confirm(String uid) async => confirmed.add(uid);
}

ProviderScope _app(
  AuthRepository auth, {
  DogRepository? dogs,
  UserRepository? users,
  AgeConfirmationRepository? age,
  EmailOtpAuth? otp,
  LinkOpener? opener,
  String? policyDate,
  MapLocation? location,
  PushRepository? push,
  bool browsing = false,
  bool introSeen = true,
  void Function(DogMapProps)? onMap,
}) {
  return ProviderScope(
    overrides: [
      introSeenProvider.overrideWith(() => IntroSeen(introSeen)),
      authRepositoryProvider.overrideWithValue(auth),
      if (otp != null) emailOtpAuthProvider.overrideWithValue(otp),
      dogRepositoryProvider.overrideWithValue(
        dogs ?? _FakeDogRepository(const []),
      ),
      userRepositoryProvider.overrideWithValue(
        users ?? _RecordingUserRepository(),
      ),
      ageConfirmationRepositoryProvider.overrideWithValue(
        age ?? _FakeAgeRepository(),
      ),
      if (browsing) ...[
        signedOutBrowsingProvider.overrideWithValue(true),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      ],
      if (opener != null) linkOpenerProvider.overrideWithValue(opener),
      if (policyDate != null) policyDateProvider.overrideWithValue(policyDate),
      if (push != null) pushRepositoryProvider.overrideWithValue(push),
      if (location != null) ...[
        mapLocationProvider.overrideWithValue(location),
        myPositionProvider.overrideWith((ref) async => null),
        // MapLibre's platform view isn't there in a widget test.
        dogMapBuilderProvider.overrideWithValue((props) {
          onMap?.call(props);
          return const SizedBox.expand();
        }),
      ],
      boardRepositoryProvider.overrideWithValue(FakeBoardRepository()),
      confirmationRepositoryProvider
          .overrideWithValue(FakeConfirmationRepository()),
    ],
    child: const PawIdApp(),
  );
}

/// A phone with notifications allowed, and the server's rows for it.
class _PushPhone implements PushRepository, PushRefusal {
  bool on = true;

  /// Whether iOS hands this phone notifications (registered for them).
  bool listening = false;

  /// The server can't be reached.
  bool offline = false;
  bool row = false;
  final areas = <String>{};

  /// Every full sync asks for the token.
  int syncs = 0;

  @override
  Future<bool> allowed() async => on;

  @override
  Future<bool> refused() async => !on;

  @override
  Future<bool> canAsk() async => false;

  @override
  Future<bool> requestPermission() async => on;

  @override
  Future<String?> token() async {
    syncs++;
    listening = true;
    return 'tok-1';
  }

  @override
  Future<void> deleteToken() async => listening = false;

  void _reach() {
    if (offline) throw StateError('offline');
  }

  @override
  Future<void> subscribe(String topic) async {
    _reach();
    areas.add(topic);
  }

  @override
  Future<void> unsubscribe(String topic) async {
    _reach();
    areas.remove(topic);
  }

  @override
  Future<void> saveToken(String uid, String token,
      {required bool dogScanned}) async {
    _reach();
    row = true;
  }

  @override
  Future<void> removeToken(String uid, String token) async {
    _reach();
    row = false;
    areas.clear();
  }

  @override
  Future<Future<void> Function()> detach(
          String uid, String? token, List<String> topics) async =>
      () async {};

  @override
  Stream<Map<String, Object?>> taps() => const Stream.empty();
}

/// In Bengaluru, for the areas notifications are about.
class _InBengaluru extends _NoMapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;

  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      (lat: 12.97, lon: 77.59);
}

class _FakeOtpAuth implements EmailOtpAuth {
  String? saved;

  @override
  Future<void> sendSignUpLink(String email) async {}

  @override
  Future<void> setPassword(String password) async => saved = password;
}

class _NoMapLocation implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.denied;

  @override
  Future<({double lat, double lon})?> roughPosition() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  // An iPhone reports Reduce Motion as reduceMotion, never as
  // disableAnimations (that is Android's "Remove animations").
  for (final (phone, features) in [
    ('an iPhone', const FakeAccessibilityFeatures(reduceMotion: true)),
    ('Android', const FakeAccessibilityFeatures(disableAnimations: true)),
  ]) {
    testWidgets('Reduce Motion on $phone reaches every screen, also when '
        'switched while the app is open', (tester) async {
      final phoneSettings = tester.platformDispatcher;
      addTearDown(phoneSettings.clearAccessibilityFeaturesTestValue);
      bool reduced() => AppMotion.reduced(tester.element(find.byType(Navigator).first));

      await tester.pumpWidget(_app(FakeAuthRepository()));
      await tester.pump();
      expect(reduced(), isFalse);

      phoneSettings.accessibilityFeaturesTestValue = features;
      await tester.pump();
      expect(reduced(), isTrue);

      phoneSettings.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
      await tester.pump();
      expect(reduced(), isFalse);
      await tester.pumpAndSettle();
    });
  }

  setUp(() {
    // Some screens read local flags from shared_preferences.
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpApp(WidgetTester tester, Widget app) async {
    // A phone-tall viewport: the default 800x600 test surface cuts auth
    // screens mid-form, and lazily-built ListView children below the fold
    // simply don't exist to finders.
    tester.view.physicalSize = const Size(810, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app);
    await settle(tester);
  }

  group('first-run intro (sb40)', () {
    Future<void> launch(WidgetTester tester, {AppUser? user}) async {
      // As main() does: the stored flag decides.
      final seen = await readIntroSeen();
      await pumpApp(
        tester,
        _app(FakeAuthRepository(initialUser: user),
            browsing: true, location: _NoMapLocation(), introSeen: seen),
      );
    }

    Future<bool?> stored() async =>
        (await SharedPreferences.getInstance()).getBool(kIntroSeenKey);

    testWidgets('shows at the first launch; Skip ends it for good',
        (tester) async {
      await launch(tester);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text(kIntroPages.first.title), findsOneWidget);

      await tester.tap(find.byKey(const Key('intro-skip')));
      await settle(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(await stored(), isTrue);

      // The next launch goes straight to the map.
      await tester.pumpWidget(const SizedBox());
      await launch(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(MapScreen), findsOneWidget);
    });

    testWidgets('Next walks every page; the last one ends it', (tester) async {
      await launch(tester);
      // No push in a widget test, as on Android: no notifications page.
      for (final page in kIntroPages.take(3)) {
        expect(find.text(page.title), findsOneWidget);
        await tester.tap(find.byKey(const Key('intro-next')));
        await settle(tester);
      }
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(MapScreen), findsOneWidget);
      expect(await stored(), isTrue);

      await tester.pumpWidget(const SizedBox());
      await launch(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
    });

    testWidgets('a signed-in launch never shows it', (tester) async {
      await launch(tester,
          user: const AppUser(uid: 'u1', displayName: 'Meera'));
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(ScanScreen), findsOneWidget);
      expect(await stored(), isNull);
    });
  });

  group('back from the phone\'s own settings (sb50)', () {
    Future<void> away(WidgetTester tester) async {
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
    }

    Future<_PushPhone> launch(WidgetTester tester) async {
      final phone = _PushPhone();
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(
              initialUser: const AppUser(uid: 'u1', displayName: 'Meera')),
          location: _InBengaluru(),
          push: phone,
        ),
      );
      expect(phone.areas, hasLength(18));
      return phone;
    }

    for (final page in [null, '/settings']) {
      testWidgets('notifications off there takes the areas off the server, on '
          'brings them back, with ${page ?? 'no page'} over the tabs',
          (tester) async {
        final phone = await launch(tester);
        if (page != null) {
          final container =
              ProviderScope.containerOf(tester.element(find.byType(PawIdApp)));
          unawaited(container.read(routerProvider).push(page));
          await settle(tester);
          expect(find.byType(SettingsScreen), findsOneWidget);
        }
        // Twice: the second time must not depend on what the first set up.
        for (var i = 0; i < 2; i++) {
          phone.on = false;
          await away(tester);
          expect(phone.areas, isEmpty);
          expect(phone.row, isFalse);
          phone.on = true;
          await away(tester);
          expect(phone.areas, hasLength(18));
          expect(phone.row, isTrue);
          expect(phone.listening, isTrue);
        }
        if (page == null) {
          // Nothing changed there: nothing to do.
          final before = phone.syncs;
          await away(tester);
          expect(phone.syncs, before);
        }
      });
    }

    testWidgets('off and on while the server can\'t be reached: this phone gets '
        'notifications again', (tester) async {
      final phone = await launch(tester);
      phone
        ..on = false
        ..offline = true;
      await away(tester);
      expect(phone.listening, isFalse);
      phone
        ..on = true
        ..offline = false;
      await away(tester);
      expect(phone.listening, isTrue);
      expect(phone.row, isTrue);
      expect(phone.areas, hasLength(18));
    });
  });

  testWidgets('tapping the weekly recap goes to the You tab, not a page over '
      'this one (sb43)', (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Meera'))));
    expect(find.byType(ScanScreen), findsOneWidget);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(PawIdApp)));
    container.read(pendingPushTapProvider.notifier).state =
        (dogId: null, route: '/you', n: 1);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(YouScreen), findsOneWidget);
    expect(container.read(routerProvider).canPop(), isFalse);
    expect(
        tester.widget<ShellMenu>(find.byType(ShellMenu)).currentIndex, ShellTab.you);
  });

  testWidgets('Add dog starts empty after a scan was cancelled there (sb44)',
      (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Meera'))));
    final container =
        ProviderScope.containerOf(tester.element(find.byType(PawIdApp)));
    // "None of these" on a scan, then Cancel in Add dog, leaves this behind.
    container.read(addDogPrefillProvider.notifier).set(AddDogPrefill(
        photo: Uint8List.fromList([1, 2, 3]), cell: 'tdr1v9qp', scanId: 's1'));

    await tester.tap(find.text('ADD DOG'));
    await settle(tester);
    expect(find.byType(RegisterScreen), findsOneWidget);
    expect(container.read(addDogPrefillProvider), isNull);
    expect(container.read(registerWizardProvider).shots, isEmpty);
    expect(container.read(registerWizardProvider).homeCell, isNull);
  });

  testWidgets('a recap tapped with a page open waits for the tabs (sb43)',
      (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Meera'))));
    final container =
        ProviderScope.containerOf(tester.element(find.byType(PawIdApp)));
    final router = container.read(routerProvider);
    unawaited(router.push('/register'));
    await settle(tester);
    expect(find.byType(RegisterScreen), findsOneWidget);
    container.read(pendingPushTapProvider.notifier).state =
        (dogId: null, route: '/you', n: 1);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(RegisterScreen), findsOneWidget);
    expect(find.byType(YouScreen), findsNothing);

    // Done adding, on to the new dog's page: still not over the tabs' heads.
    router.pop();
    unawaited(router.push('/dog/new-id'));
    await settle(tester);
    expect(find.byType(YouScreen), findsNothing);
    expect(container.read(pendingPushTapProvider), isNotNull);

    router.pop();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(YouScreen), findsOneWidget);
  });

  group('signed out, looking around (ADR-0051)', () {
    Future<void> browse(WidgetTester tester, FakeAuthRepository auth,
        {AgeConfirmationRepository? age, EmailOtpAuth? otp}) async {
      await pumpApp(
        tester,
        _app(auth,
            age: age, otp: otp, browsing: true, location: _NoMapLocation()),
      );
    }

    String where(WidgetTester tester) => ProviderScope.containerOf(
          tester.element(find.byType(ShellMenu, skipOffstage: false).first),
        ).read(routerProvider).routerDelegate.currentConfiguration.uri.path;

    final title = find.byKey(const Key('account-sheet-title'));

    testWidgets('opens on the map with the menu, no sign-in wall',
        (tester) async {
      await browse(tester, FakeAuthRepository());

      expect(find.byType(MapScreen), findsOneWidget);
      expect(find.byType(ShellMenu), findsOneWidget);
      expect(find.text('Continue with Google'), findsNothing);
      expect(title, findsNothing);
    });

    testWidgets('a dog picked for a walk stays picked after a look at the '
        'list (sb52)', (tester) async {
      late DogMapProps map;
      await pumpApp(
        tester,
        _app(FakeAuthRepository(),
            browsing: true,
            location: _NoMapLocation(),
            dogs: _FakeDogRepository(const [
              Dog(
                id: 'kali',
                name: 'Kali',
                status: 'active',
                sex: 'unknown',
                ageBand: 'adult',
                earNotch: 'unsure',
                collar: 'unsure',
                temperamentTags: [],
                registeredBy: 'someone',
              ),
            ]),
            onMap: (props) => map = props),
      );
      ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
          .read(pinCacheProvider)
        ..put('tdr1v', [
          MapPin(
            dogId: 'kali',
            cell: 'tdr1v9q',
            kind: DogKind.street,
            name: 'Kali',
            seenAt: DateTime.now(),
          ),
        ], DateTime.now())
        ..changed('kali');
      await settle(tester);

      map.onPinTap('kali');
      await settle(tester);
      await tester.tap(find.byKey(const Key('walk-toggle')));
      await settle(tester);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(find.text('DOG WALK · 1 DOG'), findsOneWidget);

      await tester.tap(find.text('List'));
      await settle(tester);
      expect(find.byType(NearYouScreen), findsOneWidget);
      expect(find.byType(MapScreen, skipOffstage: false), findsNothing);
      await tester.tap(find.byKey(const Key('near-open-map')));
      await settle(tester);
      expect(find.text('DOG WALK · 1 DOG'), findsOneWidget);
    });

    testWidgets('signing up from the sheet asks the age and stays put',
        (tester) async {
      final auth = FakeAuthRepository();
      final age = _FakeAgeRepository(confirmedByDefault: false);
      await browse(tester, auth, age: age);
      ProviderScope.containerOf(tester.element(find.byType(ShellMenu)))
          .read(routerProvider)
          .go('/my-dogs');
      await settle(tester);
      await tester.tap(find.byKey(const Key('my-dogs-sign-up')));
      await settle(tester);
      expect(find.text('Create an account to keep your dogs'), findsOneWidget);

      await tester.tap(find.text('Continue with Google'));
      await settle(tester);
      await tester.tap(find.text('I am 18 or older'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await settle(tester);

      expect(title, findsNothing);
      expect(age.confirmed, {'google-uid'});
      expect(where(tester), '/my-dogs');
      expect(find.text('No dogs yet'), findsOneWidget);
    });

    testWidgets('My dogs: with an account, the sheet is for seeing your dogs',
        (tester) async {
      await browse(tester, FakeAuthRepository());
      ProviderScope.containerOf(tester.element(find.byType(ShellMenu)))
          .read(routerProvider)
          .go('/my-dogs');
      await settle(tester);
      await tester.tap(find.byKey(const Key('my-dogs-sign-up')));
      await settle(tester);
      expect(tester.widget<Text>(title).data, 'Create an account to keep your dogs');
      final mode = find.byKey(const Key('account-sheet-mode'));
      await tester.ensureVisible(mode);
      await settle(tester);
      await tester.tap(mode);
      await settle(tester);
      expect(tester.widget<Text>(title).data, 'Sign in to see your dogs');
    });

    testWidgets('a sign-up link opened with the sheet up asks for the password '
        'in the sheet and stays put (sb43)', (tester) async {
      final auth = FakeAuthRepository();
      final otp = _FakeOtpAuth();
      await browse(tester, auth, otp: otp);
      final container =
          ProviderScope.containerOf(tester.element(find.byType(ShellMenu)));
      container.read(routerProvider).go('/my-dogs');
      await settle(tester);
      await tester.tap(find.byKey(const Key('my-dogs-sign-up')));
      await settle(tester);

      // What the link handler does once the link is verified.
      await auth.createAccount(
          displayName: 'Meera', email: 'm@example.test', password: 'first-one');
      await container.read(pendingPasswordProvider.notifier).set(true);
      container.invalidate(authControllerProvider);
      await settle(tester);

      await tester.enterText(
          find.byKey(const Key('set-password-field')), 'my-own-password');
      await tester.enterText(
          find.byKey(const Key('set-password-again')), 'my-own-password');
      await tester.tap(find.byKey(const Key('set-password-save')));
      await settle(tester);

      expect(otp.saved, 'my-own-password');
      expect(find.byKey(const Key('set-password-field')), findsNothing);
      expect(where(tester), '/my-dogs');
      expect(find.text('No dogs yet'), findsOneWidget);
    });

    testWidgets('signing out of Set a password leaves that page (sb47)',
        (tester) async {
      final auth = FakeAuthRepository();
      await browse(tester, auth, otp: _FakeOtpAuth());
      final container =
          ProviderScope.containerOf(tester.element(find.byType(ShellMenu)));
      await auth.createAccount(
          displayName: 'Meera', email: 'm@example.test', password: 'first-one');
      await container.read(pendingPasswordProvider.notifier).set(true);
      container.invalidate(authControllerProvider);
      await settle(tester);
      expect(find.byKey(const Key('set-password-field')), findsOneWidget);
      await tester.tap(find.byKey(const Key('set-password-sign-out')));
      await settle(tester);
      expect(find.byKey(const Key('set-password-field')), findsNothing);
      expect(
          container
              .read(routerProvider)
              .routerDelegate
              .currentConfiguration
              .uri
              .path,
          '/signin');
    });

    testWidgets('a closed sheet leaves the person where they were',
        (tester) async {
      await browse(tester, FakeAuthRepository());
      ProviderScope.containerOf(tester.element(find.byType(ShellMenu)))
          .read(routerProvider)
          .go('/my-dogs');
      await settle(tester);
      await tester.tap(find.byKey(const Key('my-dogs-sign-up')));
      await settle(tester);

      // The strip of page above the sheet.
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      expect(title, findsNothing);
      expect(where(tester), '/my-dogs');
      expect(find.byKey(const Key('my-dogs-sign-up')), findsOneWidget);
    });

    testWidgets('Add dog offers an account, then carries on', (tester) async {
      await browse(tester, FakeAuthRepository());

      await tester.tap(find.text('ADD DOG'));
      await settle(tester);
      expect(find.text('Create an account to add a dog'), findsOneWidget);

      await tester.tap(find.text('Continue with Google'));
      await settle(tester);

      expect(title, findsNothing);
      // Pushed over the map, so the router's own path stays /map.
      expect(find.byType(RegisterScreen), findsOneWidget);
    });

    testWidgets('pages that write send a visitor to sign in', (tester) async {
      await browse(tester, FakeAuthRepository());
      final router =
          ProviderScope.containerOf(tester.element(find.byType(ShellMenu)))
              .read(routerProvider);

      router.go('/register');
      await settle(tester);

      expect(find.text('Continue with Google'), findsOneWidget);
      await tester.tap(find.byKey(const Key('look-around')));
      await settle(tester);
      expect(find.byType(MapScreen), findsOneWidget);
    });

    testWidgets('signing out ends on the sign-in screen', (tester) async {
      await browse(
        tester,
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Meera'),
        ),
      );
      final router =
          ProviderScope.containerOf(tester.element(find.byType(ShellMenu)))
              .read(routerProvider);
      router.go('/you');
      await settle(tester);
      await tester.tap(find.byKey(const Key('you-settings')));
      await settle(tester);

      await tester.tap(find.text('Sign out'));
      await settle(tester);

      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byKey(const Key('look-around')), findsOneWidget);
    });
  });

  testWidgets('signed-out user lands on the welcome screen', (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository()));
    await settle(tester);

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('signed-in user lands on the scanner, with the menu', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Meera Iyer'),
        ),
      ),
    );
    await settle(tester);

    expect(find.byType(ScanScreen), findsOneWidget);
    expect(find.byType(MapScreen), findsNothing);
    expect(find.byType(NearYouScreen), findsNothing);
    expect(find.text('NEAR YOU'), findsOneWidget);
    expect(find.text('SCAN'), findsOneWidget);
    expect(find.text('MY DOGS'), findsOneWidget);
    expect(find.text('ADD DOG'), findsOneWidget);
    expect(find.text('YOU'), findsOneWidget);
  });

  // sb31: the round-7 build broke on return from Google's browser page. A
  // link that opens the app (the sign-in callback, or anything else) must
  // land on a real page, signed in or not, and never throw.
  Future<void> openLink(WidgetTester tester, String url) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(MethodCall(
          'pushRouteInformation', <String, Object?>{'location': url, 'state': null})),
      (_) {},
    );
    await settle(tester);
  }

  for (final url in [
    'com.snoutbook.app://login-callback?code=abc123',
    'com.snoutbook.app://login-callback#access_token=x&refresh_token=y',
    'com.snoutbook.app://somewhere/else',
  ]) {
    testWidgets('a link back into the app is harmless: $url', (tester) async {
      await pumpApp(
        tester,
        _app(FakeAuthRepository(
            initialUser: const AppUser(uid: 'u1', displayName: 'Meera Iyer'))),
      );
      await openLink(tester, url);
      expect(tester.takeException(), isNull);
      expect(find.byType(ScanScreen), findsOneWidget);
    });
  }

  testWidgets('signed out, the sign-in callback lands on sign-in', (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository()));
    await openLink(tester, 'com.snoutbook.app://login-callback?code=abc123');
    expect(tester.takeException(), isNull);
    expect(find.text('Continue with Google'), findsOneWidget);
  });

  testWidgets('the Near you tab opens on the map; the list is one tap away', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Meera Iyer'),
        ),
        // Location off: the map screen without a platform map view.
        location: _NoMapLocation(),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('NEAR YOU'));
    await settle(tester);
    expect(find.byType(MapScreen), findsOneWidget);
    expect(find.byType(NearYouScreen), findsNothing);

    await tester.tap(find.byKey(const Key('map-open-list')));
    await settle(tester);
    expect(find.byType(NearYouScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('near-open-map')));
    await settle(tester);
    expect(find.byType(MapScreen), findsOneWidget);

    // Tapping the tab again from the list goes back to the map.
    await tester.tap(find.byKey(const Key('map-open-list')));
    await settle(tester);
    await tester.tap(find.text('NEAR YOU'));
    await settle(tester);
    expect(find.byType(MapScreen), findsOneWidget);
    expect(find.byType(NearYouScreen), findsNothing);
  });

  group('18+ gate', () {
    const me = AppUser(uid: 'u1', displayName: 'Meera Iyer');

    testWidgets('an account that has not confirmed is asked first', (
      tester,
    ) async {
      final age = _FakeAgeRepository(confirmedByDefault: false);
      await pumpApp(
        tester,
        _app(FakeAuthRepository(initialUser: me), age: age),
      );

      expect(find.text('Confirm your age'), findsOneWidget);
      expect(find.text('ADD DOG'), findsNothing);

      // Continue does nothing until the box is ticked.
      await tester.tap(find.text('Continue'));
      await settle(tester);
      expect(age.confirmed, isEmpty);
      expect(find.text('Confirm your age'), findsOneWidget);

      await tester.tap(find.text('I am 18 or older'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await settle(tester);

      expect(age.confirmed, {'u1'});
      expect(find.text('ADD DOG'), findsOneWidget);
    });

    testWidgets('someone who accepts at the gate is not told of a change', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          age: _FakeAgeRepository(confirmedByDefault: false),
          policyDate: '2026-12-05',
        ),
      );
      await tester.tap(find.text('I am 18 or older'));
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await settle(tester);

      expect(find.text('ADD DOG'), findsOneWidget);
      expect(find.byKey(const Key('menu-badge-You')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(policySeenKey('u1')), '2026-12-05');
    });

    testWidgets('an account from before is told once, in Settings', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _app(FakeAuthRepository(initialUser: me), policyDate: '2026-12-05'),
      );
      // G4: no banner over the app, a dot on You and on the gear.
      expect(find.text(kPolicyNoticeTitle), findsNothing);
      expect(find.byKey(const Key('menu-badge-You')), findsOneWidget);

      await tester.tap(find.text('YOU'));
      await settle(tester);
      expect(find.byType(YouScreen), findsOneWidget);
      expect(find.byKey(const Key('settings-badge')), findsOneWidget);
      await tester.tap(find.byKey(const Key('you-settings')));
      await settle(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text(kPolicyNoticeTitle), findsOneWidget);

      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.text(kPolicyNoticeTitle), findsNothing);
      expect(find.byKey(const Key('menu-badge-You')), findsNothing);
    });

    testWidgets('the gate links the terms and the privacy policy', (
      tester,
    ) async {
      final opened = <Uri>[];
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          age: _FakeAgeRepository(confirmedByDefault: false),
          opener: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      );

      await tester.tap(find.text('Terms of Service'));
      await tester.tap(find.text('Privacy Policy'));
      await settle(tester);
      expect(opened, [kTermsUrl, kPrivacyPolicyUrl]);
    });

    testWidgets('signing out from the gate goes back to the welcome screen', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          age: _FakeAgeRepository(confirmedByDefault: false),
        ),
      );

      await tester.tap(find.text('Sign out'));
      await settle(tester);
      expect(find.text('Continue with Google'), findsOneWidget);
    });
  });

  group('Settings: rules and complaints', () {
    const me = AppUser(uid: 'u1', displayName: 'Meera Iyer');

    Future<void> openSettings(WidgetTester tester) async {
      await tester.tap(find.text('YOU'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('you-settings')));
      await settle(tester);
      await tester.dragUntilVisible(
        find.text('Grievance contact'),
        find.descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        ).first,
        const Offset(0, -200),
      );
      await tester.pump();
    }

    testWidgets('a checked photo is said to teach Snoutbook', (
      tester,
    ) async {
      await pumpApp(tester, _app(FakeAuthRepository(initialUser: me)));
      await openSettings(tester);
      await tester.tap(find.byKey(const Key('about-photos')));
      await settle(tester);
      expect(
        find.textContaining(
          'stays to teach Snoutbook to recognise dogs (Privacy Policy, '
          'sections 5 and 7).',
        ),
        findsOneWidget,
      );
    });

    testWidgets('each row opens its page or mail', (tester) async {
      final opened = <Uri>[];
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          opener: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      );
      await openSettings(tester);

      expect(find.text(kGrievanceEmail), findsOneWidget);
      await tester.tap(find.text('Privacy Policy'));
      await tester.tap(find.text('Terms of Service'));
      await tester.tap(find.text('Grievance contact'));
      await settle(tester);

      expect(opened, [kPrivacyPolicyUrl, kTermsUrl, kGrievanceMailUri]);
      expect(kGrievanceMailUri.scheme, 'mailto');
      expect(kGrievanceMailUri.path, kGrievanceEmail);
    });

    testWidgets('the last row mails support', (tester) async {
      final opened = <Uri>[];
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          opener: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      );
      await tester.tap(find.text('YOU'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('you-settings')));
      await settle(tester);
      await tester.dragUntilVisible(
        find.text('Contact support'),
        find.descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        ).first,
        const Offset(0, -200),
      );
      await tester.pump();

      expect(find.text(kSupportEmail), findsOneWidget);
      await tester.tap(find.text('Contact support'));
      await settle(tester);
      expect(opened, [kSupportMailUri]);
      expect(kSupportMailUri.toString(), 'mailto:support@snoutbook.in');
    });

    testWidgets('when no mail app opens, the address is shown instead', (
      tester,
    ) async {
      await pumpApp(
        tester,
        _app(
          FakeAuthRepository(initialUser: me),
          opener: (uri) async => false,
        ),
      );
      await openSettings(tester);

      await tester.tap(find.text('Grievance contact'));
      await settle(tester);
      expect(find.text('Write to $kGrievanceEmail'), findsOneWidget);
    });
  });

  testWidgets('the menu switches tabs and stays put', (tester) async {
    await pumpApp(
      tester,
      _app(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'u1', displayName: 'Meera Iyer'),
        ),
      ),
    );

    await tester.tap(find.text('MY DOGS'));
    await settle(tester);

    expect(find.text('No dogs yet'), findsOneWidget);
    expect(find.text('ADD DOG'), findsOneWidget);
  });

  testWidgets('there is no way in without an account', (tester) async {
    await pumpApp(tester, _app(FakeAuthRepository()));

    await tester.scrollUntilVisible(
      find.text('Create account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('without an account'), findsNothing);
    expect(find.textContaining('guest'), findsNothing);
  });

  testWidgets('a new account is told to confirm its email, and can resend', (
    tester,
  ) async {
    final auth = FakeAuthRepository()..confirmEmails = true;
    await pumpApp(tester, _app(auth));

    await tester.scrollUntilVisible(
      find.text('Create account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Create account'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Your name'), 'Asha');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'asha@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'correct-horse',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    // Back on sign-in, not signed in, the address filled in.
    expect(find.byType(CreateAccountScreen), findsNothing);
    expect(find.byKey(const Key('confirm-email-note')), findsOneWidget);
    expect(find.textContaining('asha@example.com'), findsWidgets);
    expect(find.text('ADD DOG'), findsNothing);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'asha@example.com',
    );

    await tester.ensureVisible(find.text('Send it again'));
    await tester.tap(find.text('Send it again'));
    await settle(tester);
    expect(auth.resentEmails, ['asha@example.com']);
    expect(find.text('Sent. Check your email.'), findsOneWidget);
  });

  testWidgets('email sign-in works and ensures the users/{uid} profile', (
    tester,
  ) async {
    final auth = FakeAuthRepository()
      ..accounts['viraaj@example.com'] = ('correct-horse', 'Viraaj');
    final users = _RecordingUserRepository();

    await pumpApp(tester, _app(auth, users: users));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'correct-horse',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);

    expect(find.text('ADD DOG'), findsOneWidget);
    // F002-T2: first sign-in created (or repaired) the profile doc.
    expect(users.ensured.map((u) => u.displayName), contains('Viraaj'));
  });

  // F-002 AC3: a wrong password gets an inline human message — no code, no
  // dialog wall — and leaves the person on the sign-in screen to retry.
  testWidgets('a wrong password shows an inline human message', (tester) async {
    final auth = FakeAuthRepository()
      ..accounts['viraaj@example.com'] = ('correct-horse', 'Viraaj');

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'wrong',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await settle(tester);

    expect(find.textContaining('don’t match'), findsOneWidget);
    // Still on the sign-in screen, retryable, and the spinner is gone.
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('create account: a refusal stays on the form, text kept (L17)', (
    tester,
  ) async {
    final auth = FakeAuthRepository()
      ..accounts['asha@example.com'] = ('correct-horse', 'Asha');
    await pumpApp(tester, _app(auth));

    await tester.scrollUntilVisible(
      find.text('Create account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Create account'));
    await settle(tester);
    expect(find.textContaining('already an account'), findsNothing,
        reason: 'no error before anything was sent');
    await tester.enterText(find.widgetWithText(TextFormField, 'Your name'), 'Asha');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'asha@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'correct-horse',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Create account'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    expect(find.byType(CreateAccountScreen), findsOneWidget);
    expect(find.textContaining('already an account'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Asha'), findsOneWidget);
  });

  testWidgets('create account: short password blocks, valid form signs in', (
    tester,
  ) async {
    final auth = FakeAuthRepository();

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.scrollUntilVisible(
      find.text('Create account'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Create account'));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Your name'),
      'Viraaj',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'short',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Create account'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    // 8-char minimum (security.md) enforced inline before any network call.
    expect(find.text('Passwords need at least 8 characters'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'long-enough-now',
    );
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Create account'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await settle(tester);

    expect(find.text('ADD DOG'), findsOneWidget);
    expect(auth.accounts.containsKey('viraaj@example.com'), isTrue);
  });

  testWidgets('password reset fires from the sign-in screen', (tester) async {
    final auth = FakeAuthRepository();

    await pumpApp(tester, _app(auth));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'viraaj@example.com',
    );
    await tester.scrollUntilVisible(
      find.text('Forgot password?'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Forgot password?'));
    await settle(tester);

    expect(auth.resetEmails, ['viraaj@example.com']);
    // Same copy whether or not the account exists (no enumeration).
    expect(find.textContaining('reset email is on its way'), findsOneWidget);
  });

  // Regression: with a never-failing fake, a sign-in error was invisible — the
  // router held on the splash spinner forever. Real auth fails routinely, so
  // the failure has to be visible and retryable.
  testWidgets('a failed sign-in shows why, instead of spinning forever', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _app(_FailingAuthRepository(AuthFailureKind.signInDisabled)),
    );
    await settle(tester);

    await tester.tap(find.text('Continue with Google'));
    await settle(tester);

    expect(find.textContaining('isn’t available'), findsOneWidget);
    // The spinner must be gone: a stuck user with no message never reports it.
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an auth error redirects off the splash gate to sign-in', (
    tester,
  ) async {
    // Errors while resolving the *initial* session must not strand the user on
    // the splash screen either.
    await pumpApp(
      tester,
      _app(
        _FailingAuthRepository(AuthFailureKind.network, failOnStartup: true),
      ),
    );
    // The splash says offline while Riverpod retries (up to 6.4 s apart, ten
    // times) and draws no frames meanwhile, so let the clock run the retries out.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 7));
    }
    // Ends on sign-in, which has no shimmer, so this one can settle normally.
    await tester.pumpAndSettle();

    expect(find.textContaining('couldn’t reach Snoutbook'), findsOneWidget);
  });

  // R9-1: the grid paper on every screen, in light and dark. Each route is
  // drawn for real and the grid's own colour counted in the middle of the
  // screen: a screen that paints its own page colour (as LargeTitleScaffold
  // did) hides it and counts 0.
  group('the grid paper (R9-1)', () {
    const me = AppUser(uid: 'u1', displayName: 'Meera Iyer');
    const shot = Key('grid-shot');

    /// Pixels in [band] that are the grid's colour.
    Future<int> gridPixels(WidgetTester tester, Color grid, Rect band) async {
      final boundary =
          tester.renderObject(find.byKey(shot)) as RenderRepaintBoundary;
      final captured = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData();
        final width = image.width;
        image.dispose();
        return (bytes!, width);
      });
      final (bytes, width) = captured!;
      final argb = grid.toARGB32();
      final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
      var n = 0;
      for (var y = band.top.toInt(); y < band.bottom.toInt(); y++) {
        for (var x = band.left.toInt(); x < band.right.toInt(); x++) {
          final i = (y * width + x) * 4;
          if ((bytes.getUint8(i) - r).abs() <= 3 &&
              (bytes.getUint8(i + 1) - g).abs() <= 3 &&
              (bytes.getUint8(i + 2) - b).abs() <= 3) {
            n++;
          }
        }
      }
      return n;
    }

    for (final brightness in Brightness.values) {
      final tokens = SnoutTokens.of(brightness);

      testWidgets('Increase Contrast on the phone: stronger words and lines '
          '(${brightness.name}, sb52)', (tester) async {
        double contrast(Color a, Color b) {
          final (x, y) = (a.computeLuminance() + .05, b.computeLuminance() + .05);
          return x > y ? x / y : y / x;
        }

        final phone = tester.platformDispatcher
          ..platformBrightnessTestValue = brightness;
        addTearDown(phone.clearPlatformBrightnessTestValue);
        addTearDown(phone.clearAccessibilityFeaturesTestValue);
        await pumpApp(tester, _app(FakeAuthRepository()));
        SnoutTokens now() => tester
            .element(find.byType(Scaffold).first)
            .snout;
        expect(now().ink, tokens.ink);

        phone.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(highContrast: true);
        await settle(tester);
        final t = now();
        expect(t.brightness, brightness);
        for (final on in [t.paper, t.raised, t.grid]) {
          for (final words in [
            t.ink,
            t.inkMuted,
            t.tomatoInk,
            t.mintInk,
            t.highlighterInk,
          ]) {
            expect(contrast(words, on), greaterThanOrEqualTo(7));
          }
          expect(contrast(t.rule, on), greaterThanOrEqualTo(3));
        }
        expect(contrast(t.onInk, t.ink), greaterThanOrEqualTo(7));
        for (final fill in [t.highlighter, t.tomato, t.mint]) {
          expect(contrast(t.onHighlighter, fill), greaterThanOrEqualTo(7));
        }
      });

      testWidgets('signed in, every main screen shows it (${brightness.name})',
          (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpApp(
          tester,
          RepaintBoundary(
            key: shot,
            child: _app(
              FakeAuthRepository(initialUser: me),
              location: _NoMapLocation(),
            ),
          ),
        );
        final router =
            ProviderScope.containerOf(tester.element(find.byType(PawIdApp)))
                .read(routerProvider);
        const middle = Rect.fromLTRB(0, 400, 810, 1400);
        for (final path in [
          '/near',
          '/my-dogs',
          '/you',
          '/settings',
          '/settings/about/safety',
          '/settings/delete-account',
          '/settings/review',
        ]) {
          router.go(path);
          await settle(tester);
          expect(
            await gridPixels(tester, tokens.grid, middle),
            greaterThan(1500),
            reason: '$path shows no grid paper',
          );
          if (path == '/you') {
            // The tab menu sits on the grid too, not on a fill of its own.
            final menu = tester.getRect(find.byType(ShellMenu));
            expect(
              await gridPixels(tester, tokens.grid, menu),
              greaterThan(200),
              reason: 'the tab menu shows no grid paper',
            );
          }
        }
      });

      testWidgets('signed out, sign-in and sign-up show it (${brightness.name})',
          (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpApp(
          tester,
          RepaintBoundary(key: shot, child: _app(FakeAuthRepository())),
        );
        final router =
            ProviderScope.containerOf(tester.element(find.byType(PawIdApp)))
                .read(routerProvider);
        for (final path in ['/signin', '/signup']) {
          router.go(path);
          await settle(tester);
          expect(
            await gridPixels(
                tester, tokens.grid, const Rect.fromLTRB(0, 0, 810, 1800)),
            greaterThan(1500),
            reason: '$path shows no grid paper',
          );
        }
      });
    }
  });
}

class _FailingAuthRepository implements AuthRepository {
  _FailingAuthRepository(this.kind, {this.failOnStartup = false});

  final AuthFailureKind kind;
  final bool failOnStartup;

  @override
  Future<AppUser?> currentUser() async {
    if (failOnStartup) throw AuthFailure(kind);
    return null;
  }

  @override
  Future<String?> idToken({bool forceRefresh = false}) async => null;

  @override
  Future<AppUser> signInWithEmail(String email, String password) =>
      throw AuthFailure(kind);

  @override
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) => throw AuthFailure(kind);

  @override
  Future<AppUser> signInWithGoogle() => throw AuthFailure(kind);

  @override
  Future<AppUser> signInWithApple() => throw AuthFailure(kind);

  @override
  Future<void> resendConfirmation(String email) => throw AuthFailure(kind);

  @override
  Future<void> sendPasswordReset(String email) => throw AuthFailure(kind);

  @override
  Future<void> signOut() async {}

  @override
  Future<void> updateDisplayName(String displayName) => throw AuthFailure(kind);

  @override
  Future<void> deleteAccount() => throw AuthFailure(kind);

  @override
  Future<void> reauthenticate({String? password}) => throw AuthFailure(kind);
}

/// The scanner's skeleton shimmers until the camera answers. In tests it never
/// does, so pumpAndSettle would never return; a timed pump covers the route
/// changes and chained fake futures these tests wait on.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
