// A walk through the main screens on an Android emulator, for looking at
// (android-emulator.yml). Nothing here touches Firebase data: every
// repository is a fake, so the run neither reads nor writes dev2, and the
// screens show the same dogs every time. The platform side is real: camera,
// location, maps, the system bars, the keyboard, dark mode, the back button.
//
// The pictures are taken by the runner with `adb screencap`, so they show
// what a phone shows (status and navigation bars, platform views such as the
// map and the camera), not only Flutter's own layer. The test prints
// `TOUR:SHOT <name>` and waits; the runner script sees the line and takes the
// picture. `TOUR:NIGHT on|off` and `TOUR:BACK` ask the runner to switch dark
// mode or press the system back button.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pawid/features/shell/presentation/policy_notice_card.dart'
    show kPolicyNoticeTitle;
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/router/app_router.dart';
import 'package:pawid/features/auth/application/signed_out.dart';
import 'package:pawid/features/welcome/application/intro_seen.dart';
import 'package:pawid/features/welcome/presentation/welcome_screen.dart';
import 'package:pawid/core/theme/font_licenses.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/board/pack_board.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/features/register/presentation/add_dog_photos_page.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';
import 'package:pawid/features/map/presentation/map_share.dart';
import 'package:pawid/features/scan/presentation/ask_place.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/main.dart';

import '../test/fakes/fake_board_repository.dart';
import '../test/fakes/fake_comments_repository.dart';
import '../test/fakes/fake_confirmation_repository.dart';

const _me = AppUser(uid: 'tour-user', displayName: 'Asha');

/// A week's board for the You shots: Asha fifth, so the dials and the rows
/// both show (round 8).
FakeBoardRepository _tourBoard() {
  final week = weekKeyOf(DateTime.now());
  Score s(int points, String name) => Score(
      points: points + 200,
      met: points ~/ 5,
      added: points ~/ 20,
      weekKey: week,
      weekPoints: points,
      weekMet: points ~/ 5,
      weekAdded: points ~/ 20,
      name: name);
  final people = [
    ('p1', 'Meera', 186), ('p2', 'Kabir', 142), ('p3', 'Ishaan', 118),
    ('p4', 'Zoya', 96), (_me.uid, _me.displayName, 74), ('p6', 'Rohan', 61),
    ('p7', 'Tara', 45), ('p8', 'Dev', 30), ('p9', 'Nina', 18),
  ];
  return FakeBoardRepository(
    mine: s(74, _me.displayName),
    rows: [for (final (uid, name, p) in people) BoardRow(uid: uid, score: s(p, name))],
  );
}

// Around Indiranagar, Bengaluru; the runner puts the emulator's GPS here too.
const _lat = 12.9716, _lon = 77.6412;

Dog _dog(String id, String name, DogKind kind, double dLat, double dLon,
        {String sex = 'female', String? breed}) =>
    Dog(
      id: id,
      name: name,
      status: 'active',
      sex: sex,
      ageBand: 'adult',
      earNotch: kind == DogKind.street ? 'yes' : 'no',
      collar: kind == DogKind.pet ? 'yes' : 'no',
      temperamentTags: const [],
      registeredBy: _me.uid,
      areaLabel: 'Indiranagar',
      city: 'Bengaluru',
      homeSource: 'area',
      approxGeohash: encodeGeohash(_lat + dLat, _lon + dLon, precision: 5),
      kind: kind,
      breedLabel: breed,
      createdAt: DateTime.now().subtract(const Duration(days: 9)),
    );

// Where each dog's pin sits, as offsets from the tour's spot.
const _spots = {
  'tour-bruno': (0.002, -0.003),
  'tour-laddu': (-0.004, 0.002),
  'tour-coco': (0.001, 0.004),
};

final _dogs = [
  _dog('tour-bruno', 'Bruno', DogKind.street, 0.002, -0.003, sex: 'male'),
  _dog('tour-laddu', 'Laddu', DogKind.street, -0.004, 0.002),
  _dog('tour-coco', 'Coco', DogKind.pet, 0.001, 0.004, breed: 'Indie'),
];

class _Dogs implements DogRepository {
  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);
  @override
  Future<Dog?> getDog(String id) async =>
      _dogs.where((d) => d.id == id).firstOrNull;
  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);
  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      Stream.value(_dogs.where((d) => d.registeredBy == uid).toList());
  @override
  Future<String> registerDog(DogDraft draft,
          {required String registeredBy, PhotoSaved? onPhotoSaved}) =>
      throw UnsupportedError('the tour never registers');
  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {}
  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {}
  @override
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
          {required String uploadedBy, List<String>? photoIds}) async =>
      0;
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
}

class _Pins implements MapPinRepository {
  _Pins({this.fails = false});

  final bool fails;
  final _pins = [
    for (final d in _dogs)
      MapPin(
        dogId: d.id,
        cell: encodeGeohash(
            _lat + _spots[d.id]!.$1, _lon + _spots[d.id]!.$2,
            precision: d.kind!.pinPrecision),
        kind: d.kind!,
        name: d.name,
        seenAt: DateTime.now().subtract(const Duration(days: 2)),
      ),
  ];

  @override
  Future<List<MapPin>> pinsIn(String prefix) async {
    if (fails) throw Exception('tour: no network');
    return [for (final p in _pins) if (p.cell.startsWith(prefix)) p];
  }

  /// What the Near you list asks.
  @override
  Future<List<MapPin>> allPinsIn(String prefix) => pinsIn(prefix);
  @override
  Stream<MapPin?> watchPin(String dogId) =>
      Stream.value(_pins.where((p) => p.dogId == dogId).firstOrNull);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the tour never writes pins');
}

/// The emulator has no fix of its own: without this the map and the list are
/// still loading when their pictures are taken.
class _Here implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;
  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      (lat: _lat, lon: _lon);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the tour never pins a dog');
}

class _Users implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}
  @override
  Future<String?> displayNameOf(String uid) async => _me.displayName;
  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

class _Age implements AgeConfirmationRepository {
  _Age(this.confirmed);
  final bool confirmed;
  @override
  Future<bool> hasConfirmed(String uid) async => confirmed;
  @override
  Future<void> confirm(String uid) async {}
}

/// Push as an iPhone has it (the Android tour's own has no switches to save),
/// so Dog updates shows every toggle, allowed.
class _Push implements PushRepository, PushPrefsWriter {
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool> allowed() async => true;
  @override
  Future<bool> canAsk() async => false;
  @override
  Future<String?> token() async => 'tour';
  @override
  Stream<Map<String, Object?>> taps() => const Stream.empty();
  @override
  Future<void> savePrefs(String uid, String token,
      {required bool dogScanned,
      required bool comments,
      required bool weekly}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

Widget _app(
        {AppUser? user,
        bool adult = true,
        String? policyDate,
        bool pinsFail = false,
        FakeAuthRepository? auth,
        bool browsing = false,
        bool intro = false,
        bool push = false}) =>
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        authRepositoryProvider
            .overrideWithValue(auth ?? FakeAuthRepository(initialUser: user)),
        if (browsing) signedOutBrowsingProvider.overrideWithValue(true),
        introSeenProvider.overrideWith(() => IntroSeen(!intro)),
        if (push) pushRepositoryProvider.overrideWithValue(_Push()),
        dogRepositoryProvider.overrideWithValue(_Dogs()),
        mapPinRepositoryProvider.overrideWithValue(_Pins(fails: pinsFail)),
        mapLocationProvider.overrideWithValue(_Here()),
        userRepositoryProvider.overrideWithValue(_Users()),
        ageConfirmationRepositoryProvider.overrideWithValue(_Age(adult)),
        if (policyDate != null)
          policyDateProvider.overrideWithValue(policyDate),
        boardRepositoryProvider.overrideWithValue(_tourBoard()),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      ],
      child: const PawIdApp(),
    );

// A 1x1 PNG: the fake dogs have no photo, and the pick screen only needs one
// to hang its header on.
final _photo = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

final _round = PickRound(
  offer: PickOffer(
    area: const {
      'tour-bruno': (score: 0.8, breedAgreement: null),
      'tour-laddu': (score: 0.5, breedAgreement: null),
    },
    candidates: const [],
    modelId: 'tour',
    topDogId: 'tour-bruno',
    topScore: 0.8,
    ticket: ConfirmationTicket(
      scanId: 'tour',
      crop: _photo,
      breedTop3: const [],
      pipelineVersion: 'tour',
    ),
  ),
  options: _dogs,
  topName: 'Bruno',
);

/// The pick screen on its own: the tour has no AI service to scan with.
Widget _pick({Widget? page, bool dark = false}) => ProviderScope(
      key: UniqueKey(),
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: _me)),
        // Sign-in waits for the profile write, so it must not be the real one.
        userRepositoryProvider.overrideWithValue(_Users()),
        mapPinRepositoryProvider.overrideWithValue(_Pins()),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        // As in PawIdApp: scaffolds are transparent over the paper.
        builder: (context, child) =>
            NotebookPaper(child: child ?? const SizedBox.shrink()),
        home: page ??
            Scaffold(
              body: SafeArea(
                child: ScanResultView(
                  photo: _photo,
                  result: ScanResult(
                      outcome: ScanOutcome.noMatch, round: _round),
                  onReset: () {},
                ),
              ),
            ),
      ),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    configureNotebookFonts();
    // Some providers build Firebase objects even when nothing reads data.
    await Firebase.initializeApp(
        options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  });

  testWidgets('android tour', (tester) async {
    // Real time passes in an integration test; pumpAndSettle would wait
    // forever on the camera preview and spinners, so pump for a while.
    Future<void> wait(int ms) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // Pumps until [done], or gives up after [ms].
    Future<bool> until(bool Function() done, {int ms = 20000}) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (!done() && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return done();
    }

    // Asks the runner script and waits for its answer, a file it leaves in the
    // app's cache once the thing is done. It can be seconds behind the app; a
    // fixed wait took pictures of the wrong page or of a half-done change.
    Future<void> ask(String what) async {
      final answer = File('/data/data/com.snoutbook.app/cache/'
          'tour-${what.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_')}');
      if (answer.existsSync()) answer.deleteSync();
      // ignore: avoid_print
      print('TOUR:$what');
      if (!await until(answer.existsSync)) {
        // ignore: avoid_print
        print('TOUR:INFO no answer to $what');
      }
    }

    Future<void> shot(String name, {int settle = 2500}) async {
      await wait(settle);
      await ask('SHOT $name');
    }

    // The map's strip says [what], once the map is up: its style and tiles
    // come over the network and are drawn in software here. On failure the
    // reason lists what the page did say.
    Future<void> strip(String what) async {
      // The strip prints in capitals.
      final pattern = RegExp(what, caseSensitive: false);
      final said = await until(
          () => find.textContaining(pattern).evaluate().isNotEmpty,
          ms: 90000);
      if (!said) await ask('SHOT map-strip-missing');
      expect(said, isTrue,
          reason: 'the map strip never said $what; on screen: '
              '${[
            for (final w in find.byType(Text).evaluate())
              (w.widget as Text).data
          ].nonNulls.join(' | ')}');
    }

    Future<void> night(bool on) async {
      await ask('NIGHT ${on ? 'on' : 'off'}');
      final want = on ? Brightness.dark : Brightness.light;
      // The whole app switches, not only the phone's setting.
      expect(
          await until(() =>
              Theme.of(tester.element(find.byType(Scaffold).first))
                  .brightness ==
              want),
          isTrue,
          reason: 'the app did not follow the phone to $want');
      // The status bar's icons change after the page does.
      await wait(3000);
    }

    // Scrolls the page in view down a screen at a time, a shot after each:
    // the switches sit below the fold. The same steps run on the base branch
    // for the round 7 PR's before shots.
    Future<void> scrollShots(String name, int times) async {
      for (var i = 1; i <= times; i++) {
        final page = find.byType(Scrollable).hitTestable();
        if (page.evaluate().isEmpty) return;
        await tester.drag(page.first, const Offset(0, -450));
        await shot('$name-$i', settle: 1500);
      }
    }

    GoRouter router() =>
        ProviderScope.containerOf(tester.element(find.byType(PawIdApp)))
            .read(routerProvider);

    // Signed out.
    await tester.pumpWidget(_app());
    await shot('01-signin', settle: 4000);
    final field = find.byType(TextField);
    if (field.evaluate().isNotEmpty) {
      await tester.tap(field.first);
      await shot('02-signin-keyboard');
      FocusManager.instance.primaryFocus?.unfocus();
    }
    router().go('/signup');
    await shot('03-signup');

    // Signed in, age not confirmed yet.
    await tester.pumpWidget(_app(user: _me, adult: false));
    await shot('04-age-gate', settle: 4000);

    // Signed in, adult.
    await tester.pumpWidget(_app(user: _me));
    // The shot waits for the app to get past the splash gate.
    await shot('05-scan', settle: 5000);
    expect(find.byType(ScanScreen), findsOneWidget,
        reason: 'the app did not open on the scanner');
    // G4 (round 8): a dot on You and on the gear, the row at the top of
    // Settings; nothing over the app.
    await tester.pumpWidget(_app(user: _me, policyDate: '2026-12-05'));
    await wait(5000);
    router().go('/you');
    await shot('05b-policy-dot', settle: 3000);
    unawaited(router().push('/settings'));
    await shot('05c-policy-row', settle: 3000);
    await tester.tap(find.text(kPolicyNoticeTitle));
    await shot('05d-policy-notice-open');
    await tester.pumpWidget(_app(user: _me));
    await wait(3000);
    for (final (path, name) in [
      ('/map', '06-map'),
      ('/near', '06b-near-list'),
      ('/my-dogs', '07-my-dogs'),
      ('/register', '08-register'),
      ('/you', '09a-you'),
      ('/settings', '09-settings'),
    ]) {
      router().go(path);
      if (path == '/map') await strip('dogs? near you');
      if (path == '/near') {
        expect(
            await until(() => find.textContaining('Bruno').evaluate().isNotEmpty),
            isTrue,
            reason: 'the Near you list never showed the dogs');
      }
      // The map's tiles and pin letters come over the network.
      await shot(name, settle: path == '/map' ? 20000 : 3000);
      if (path == '/settings') await scrollShots('09-settings-scroll', 4);
    }

    // The tab itself opens on the map, from the list too.
    router().go('/near');
    await wait(1500);
    await tester.tap(find.text('NEAR YOU'));
    await wait(3000);
    expect(find.byType(MapScreen), findsOneWidget,
        reason: 'the Near you tab did not open on the map');

    // The dogs fail to load: the strip says so and the map stays.
    await tester.pumpWidget(_app(user: _me, pinsFail: true));
    await wait(3000);
    router().go('/map');
    await strip('load dogs. Are you offline');
    await shot('06c-map-load-failed');
    await tester.pumpWidget(_app(user: _me));
    await wait(3000);

    router().go('/my-dogs');
    await wait(1500);
    unawaited(router().push('/dog/tour-bruno'));
    await shot('10-dog-profile', settle: 4000);
    await scrollShots('10-dog-profile-scroll', 3);
    // Back only once the dog page is on top and its push has finished; the
    // runner first closes any system dialog that would take the Back.
    expect(
        await until(() {
          final page = find.byType(DogProfileScreen);
          if (page.evaluate().isEmpty) return false;
          final route = ModalRoute.of(tester.element(page.first));
          return route != null &&
              route.isCurrent &&
              route.animation?.status == AnimationStatus.completed;
        }),
        isTrue,
        reason: 'the dog page was not on top before Back');
    await ask('BACK');
    expect(await until(() => find.byType(DogProfileScreen).evaluate().isEmpty),
        isTrue,
        reason: 'Back did not close the dog page (see "tour: BACK to" in '
            'the job log for the window it went to)');
    await shot('11-after-back');

    await night(true);
    await shot('12-dark-my-dogs');
    router().go('/scan');
    await shot('13-dark-scan', settle: 4000);
    router().go('/map');
    await shot('14-dark-map', settle: 8000);
    router().go('/you');
    await shot('15a-dark-you', settle: 3000);
    router().go('/settings');
    await shot('15-dark-settings');
    unawaited(router().push('/dog/tour-laddu'));
    await shot('16-dark-dog-profile', settle: 4000);
    await night(false);

    // Pick the dog (ADR-0038): a tap on a dog is the pick (round 8). "New
    // dog" opens Add dog, which this harness has no route for.
    Finder option(String name) => find.byWidgetPredicate((w) =>
        w is Semantics && (w.properties.label ?? '').startsWith(name));
    await tester.pumpWidget(_pick());
    await shot('17-pick', settle: 3000);
    await tester.tap(option('Laddu'));
    await shot('19-pick-reveal', settle: 3000);
    await tester.pumpWidget(_pick(page: const AskPlaceScreen()));
    await shot('21-ask-place', settle: 8000);
    await tester.pumpWidget(_pick(dark: true));
    await shot('22-dark-pick', settle: 3000);

    // Register's map switch, on its own: the tour can't take the photos that
    // lead to the wizard's last step.
    await tester.pumpWidget(_pick(
        page: Scaffold(
      appBar: AppBar(title: const Text('Add a dog')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: MapShowToggle(
            kind: DogKind.street, value: true, onChanged: (_) {}),
      ),
    )));
    await shot('23-register-map-switch');

    // Add dog's first page with photos in it (08-register is the empty one).
    await tester.pumpWidget(_pick(
        page: AddDogPhotosPage(
      initial: [
        for (var i = 0; i < 3; i++)
          CameraShot(bytes: _photo, source: ShotSource.values.first),
      ],
      onNext: (_) {},
      onCancel: () {},
    )));
    await shot('24-add-dog-photos', settle: 3000);

    // Settings -> Dog updates.
    await tester.pumpWidget(_app(user: _me, push: true));
    await wait(3000);
    router().go('/settings');
    await wait(1500);
    unawaited(router().push('/settings/notifications'));
    await shot('25-dog-updates', settle: 4000);
    await night(true);
    await shot('25b-dark-dog-updates');
    await night(false);

    // The sign-up guide's pictures (sb40): the first-run intro, then signing
    // up from My dogs as an iPhone shows it (Sign in with Apple first), the
    // check-your-email note and the 18+ question.
    final auth = FakeAuthRepository()..confirmEmails = true;
    await tester.pumpWidget(
        _app(
            auth: auth,
            browsing: true,
            intro: true,
            adult: false,
            push: true));
    for (var i = 1; i <= kIntroPages.length; i++) {
      await shot('30-intro-$i', settle: 3000);
      if (i < kIntroPages.length) {
        await tester.tap(find.byKey(const Key('intro-next')));
      }
    }
    // Not now: the button above it raises Android's own permission dialog.
    await tester.tap(find.byKey(const Key('intro-not-now')));
    await shot('30-intro-done', settle: 8000);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      router().go('/my-dogs');
      await wait(3000);
      await tester.tap(find.byKey(const Key('my-dogs-sign-up')));
      await shot('31-account-sheet', settle: 3000);
      Finder field(String label) =>
          find.widgetWithText(TextFormField, label).last;
      await tester.enterText(field('Your name'), 'Asha');
      await tester.enterText(field('Email'), 'asha@example.com');
      await tester.enterText(field('Password'), 'a-long-password');
      FocusManager.instance.primaryFocus?.unfocus();
      await wait(2500);
      await shot('31b-typed', settle: 1000);
      // The sheet scrolls, so the button may not be built yet.
      final submit = find.byKey(const Key('account-sheet-submit'));
      try {
        await tester.dragUntilVisible(
            submit, find.byType(Scrollable).last, const Offset(0, -200));
        await tester.tap(submit);
        await shot('32-check-email', settle: 3000);
      } on Object catch (e) {
        debugPrint('tour: no account-sheet submit ($e)');
      }
      final google = find.text('Continue with Google');
      if (google.evaluate().isNotEmpty) {
        await tester.tap(google.last);
        await shot('33-age', settle: 3000);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
