// The website's pictures of the app (snoutbook.in, site/img/shots), taken on
// an iPhone simulator by ios-testflight.yml when it runs with `shots` on.
//
// Every repository is a fake, so the run neither reads nor writes any
// Firebase data. The dogs are six real ones from the app (site_dogs.dart,
// photos without metadata); the people on the pack board are made up. The
// platform side is real: the map, the system bars, light and dark mode.
//
// The pictures are taken by the runner with `xcrun simctl io screenshot`, so
// they show what a phone shows, platform views included. The test prints
// `SITE:SHOT <name>` and waits; .github/scripts/site-shots.sh sees the line,
// takes the picture and leaves an answer file in the app's temporary folder.
// `SITE:NIGHT on|off` asks it to switch the simulator's appearance.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/key_frame.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/router/app_router.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/font_licenses.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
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
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/register/presentation/celebration.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/scan/presentation/scan_wait.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/main.dart';

import '../test/fakes/fake_board_repository.dart';
import '../test/fakes/fake_comments_repository.dart';
import '../test/fakes/fake_confirmation_repository.dart';
import 'site_dogs.dart';

const _me = AppUser(uid: 'site-me', displayName: 'Asha');

// Bengali Market, New Delhi: near where most of these dogs live.
const _lat = 28.6293, _lon = 77.2335;

final _photos = {for (final d in siteDogs) d.id: d.jpeg};

final _dogs = [
  for (final (i, d) in siteDogs.indexed)
    Dog(
      id: d.id,
      name: d.name,
      status: 'active',
      sex: d.sex,
      ageBand: d.ageBand,
      earNotch: d.kind == 'street' ? 'yes' : 'no',
      collar: d.kind == 'pet' ? 'yes' : 'no',
      temperamentTags: d.temperament,
      // Asha added the first three; the others came from other people.
      registeredBy: i < 3 ? _me.uid : 'site-other-$i',
      areaLabel: d.area,
      city: 'New Delhi',
      homeSource: 'area',
      approxGeohash: encodeGeohash(_lat + d.spot.dLat, _lon + d.spot.dLon,
          precision: 5),
      kind: d.kind == 'pet' ? DogKind.pet : DogKind.street,
      breedLabel: d.breed,
      photoBase64: d.jpeg,
      primaryPhotoId: '${d.id}-key',
      keyFrame: KeyFrame.fromCrop(d.crop),
      createdAt: DateTime.now().subtract(Duration(days: 3 + 5 * i)),
    ),
];

Dog _dog(String id) => _dogs.firstWhere((d) => d.id == id);

class _Dogs implements DogRepository {
  @override
  Stream<List<Dog>> watchDogs() =>
      Stream.value([for (final d in _dogs) if (d.registeredBy == _me.uid) d]);
  @override
  Future<Dog?> getDog(String id) async =>
      _dogs.where((d) => d.id == id).firstOrNull;
  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value([
        DogPhotoDoc(
          id: '$dogId-key',
          type: 'body',
          frame: _dog(dogId).keyFrame,
          uploadedBy: _dog(dogId).registeredBy,
          inlineData: _photos[dogId],
          createdAt: _dog(dogId).createdAt,
        ),
      ]);
  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);
  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      Stream.value([for (final d in _dogs) if (d.registeredBy == uid) d]);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the site shots never write dogs');
}

class _Pins implements MapPinRepository {
  final _pins = [
    for (final d in siteDogs)
      MapPin(
        dogId: d.id,
        cell: encodeGeohash(_lat + d.spot.dLat, _lon + d.spot.dLon,
            precision: _dog(d.id).kind!.pinPrecision),
        kind: _dog(d.id).kind!,
        name: d.name,
        seenAt: DateTime.now().subtract(const Duration(days: 1)),
      ),
  ];

  @override
  Future<List<MapPin>> pinsIn(String prefix) async =>
      [for (final p in _pins) if (p.cell.startsWith(prefix)) p];
  @override
  Future<List<MapPin>> allPinsIn(String prefix) => pinsIn(prefix);
  @override
  Stream<MapPin?> watchPin(String dogId) =>
      Stream.value(_pins.where((p) => p.dogId == dogId).firstOrNull);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the site shots never write pins');
}

class _Here implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;
  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      (lat: _lat, lon: _lon);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the site shots never pin a dog');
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
  @override
  Future<bool> hasConfirmed(String uid) async => true;
  @override
  Future<void> confirm(String uid) async {}
}

// A week on the pack board. The names are made up.
final _week = weekKeyOf(DateTime.now());
Score _score(String name, int points, int met, int added) => Score(
      name: name,
      points: points * 3,
      met: met * 3,
      added: added * 2,
      weekKey: _week,
      weekPoints: points,
      weekMet: met,
      weekAdded: added,
    );
final _board = FakeBoardRepository(
  rows: [
    BoardRow(uid: 'site-p1', score: _score('Kabir', 95, 9, 5)),
    BoardRow(uid: 'site-p2', score: _score('Meera', 70, 8, 3)),
    BoardRow(uid: _me.uid, score: _score('Asha', 55, 5, 3)),
    BoardRow(uid: 'site-p4', score: _score('Rohan', 40, 4, 2)),
    BoardRow(uid: 'site-p5', score: _score('Ishita', 25, 3, 1)),
    BoardRow(uid: 'site-p6', score: _score('Dev', 15, 3, 0)),
  ],
  mine: _score('Asha', 55, 5, 3),
  dogs: [
    for (final (i, d) in siteDogs.indexed)
      DogScore(
          dogId: d.id,
          name: d.name,
          scans: 40 - 6 * i,
          weekKey: _week,
          weekScans: 12 - 2 * i),
  ],
);

Widget _scope(Widget child) => ProviderScope(
      key: UniqueKey(),
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: _me)),
        dogRepositoryProvider.overrideWithValue(_Dogs()),
        mapPinRepositoryProvider.overrideWithValue(_Pins()),
        mapLocationProvider.overrideWithValue(_Here()),
        userRepositoryProvider.overrideWithValue(_Users()),
        ageConfirmationRepositoryProvider.overrideWithValue(_Age()),
        boardRepositoryProvider.overrideWithValue(_board),
        // No "policy changed" dot on You in the website's pictures.
        policyDateProvider.overrideWithValue(kPolicyDatePlaceholder),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      ],
      child: child,
    );

Widget _app() => _scope(const PawIdApp());

// The pick screen after pointing the camera at Winger: the scan itself needs
// the AI service, which this run doesn't call.
final _scanned = base64Decode(siteDogs.first.jpeg);
PickRound get _round => PickRound(
      offer: PickOffer(
        area: {
          for (final (i, d) in siteDogs.indexed)
            d.id: (score: 0.82 - 0.1 * i, breedAgreement: null),
        },
        candidates: const [],
        modelId: 'site',
        topDogId: siteDogs.first.id,
        topScore: 0.82,
        ticket: ConfirmationTicket(
          scanId: 'site',
          crop: _scanned,
          breedTop3: const [],
          pipelineVersion: 'site',
        ),
      ),
      options: _dogs,
      topName: siteDogs.first.name,
    );

/// One screen on its own, on the notebook page, for the moments the app only
/// reaches through the camera or the AI service.
Widget _alone(Widget page, {required bool dark, bool bar = false}) =>
    _scope(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? buildDarkTheme() : buildLightTheme(),
      builder: (context, child) =>
          NotebookPaper(child: child ?? const SizedBox.shrink()),
      home: Scaffold(
        appBar: bar ? AppBar() : null,
        body: SafeArea(child: page),
      ),
    ));

/// Step 1: the photo just taken, while the app looks for the dog (the
/// simulator has no camera to show).
Widget _scan({required bool dark}) => _alone(
    ScanWaitView(photo: Uint8List.fromList(_scanned)),
    dark: dark,
    bar: true);

/// Step 2: which dog is it? A tap on a dog is the pick (round 8).
Widget _pick({required bool dark}) => _alone(
    ScanResultView(
      photo: Uint8List.fromList(_scanned),
      result: ScanResult(outcome: ScanOutcome.noMatch, round: _round),
      onReset: () {},
    ),
    dark: dark,
    bar: true);

/// Step 3: a new dog in the book, the celebration (round 8, spec 3.6).
Widget _added({required bool dark}) {
  final d = siteDogs[1];
  return _scope(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: dark ? buildDarkTheme() : buildLightTheme(),
    home: CelebrationScreen(
      dogId: d.id,
      dogName: d.name,
      keyPhoto: base64Decode(d.jpeg),
      keyFrame: KeyFrame.fromCrop(d.crop),
      onOpenDog: () {},
      onAddAnother: () {},
      onDone: () {},
    ),
  ));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    configureNotebookFonts();
    // Some providers build Firebase objects even when nothing reads data.
    await Firebase.initializeApp(
        options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  });

  testWidgets('site shots', (tester) async {
    // Real time passes here; pumpAndSettle would wait forever on spinners
    // and the map, so pump for a while instead.
    Future<void> wait(int ms) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<bool> until(bool Function() done, {int ms = 20000}) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (!done() && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return done();
    }

    final tmp = (await getTemporaryDirectory()).path;
    final missed = <String>[];

    // Asks the runner, and waits for its answer file.
    Future<void> ask(String what) async {
      final key = what.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
      final answer = File('$tmp/site-$key');
      if (answer.existsSync()) answer.deleteSync();
      // ignore: avoid_print
      print('SITE:$what');
      if (!await until(answer.existsSync, ms: 30000)) missed.add(what);
    }

    Future<void> shot(String name, {int settle = 2500}) async {
      await wait(settle);
      await ask('SHOT $name');
    }

    Future<void> night(bool on) async {
      await ask('NIGHT ${on ? 'on' : 'off'}');
      await wait(2500);
    }

    // One section that breaks must not cost the others their pictures.
    Future<void> section(String name, Future<void> Function() body) async {
      try {
        await body();
      } catch (e, s) {
        missed.add(name);
        // ignore: avoid_print
        print('SITE:INFO $name failed: $e\n$s');
      }
    }

    GoRouter router() =>
        ProviderScope.containerOf(tester.element(find.byType(PawIdApp)))
            .read(routerProvider);

    // The map turns on the device's location, and iOS would ask over every
    // picture after it. The runner grants it now, while the app runs and
    // before any map is up (a grant before flutter drive installs the app
    // does nothing). A location grant doesn't restart a running app.
    await ask('GRANT location');

    for (final dark in [false, true]) {
      final mode = dark ? 'dark' : 'light';
      await night(dark);

      await tester.pumpWidget(_app());
      await wait(3000);

      await section('my-dogs-$mode', () async {
        router().go('/my-dogs');
        await shot('mydogs-$mode');
      });
      await section('dog-$mode', () async {
        unawaited(router().push('/dog/${siteDogs.first.id}'));
        await shot('dog-$mode', settle: 4000);
        router().pop();
        await wait(800);
      });
      await section('map-$mode', () async {
        router().go('/map');
        await shot('map-$mode', settle: 15000);
      });
      await section('board-$mode', () async {
        router().go('/you');
        await shot('board-$mode', settle: 3000);
      });

      await section('scan-$mode', () async {
        await tester.pumpWidget(_scan(dark: dark));
        await shot('scan-$mode', settle: 2500);
      });

      await section('pick-$mode', () async {
        Finder option(String name) => find.byWidgetPredicate((w) =>
            w is Semantics && (w.properties.label ?? '').startsWith(name));
        await tester.pumpWidget(_pick(dark: dark));
        await shot('pick-$mode', settle: 3000);
        await tester.tap(option(siteDogs.first.name));
        await shot('pick-reveal-$mode', settle: 3000);
      });
      await section('added-$mode', () async {
        // After the photo drops, the stamp, the points and the confetti.
        await tester.pumpWidget(_added(dark: dark));
        await shot('added-$mode', settle: 4500);
      });
    }
    await night(false);

    expect(missed, isEmpty, reason: 'pictures not taken: $missed');
  });
}
