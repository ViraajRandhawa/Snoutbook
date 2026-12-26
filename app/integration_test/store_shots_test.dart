// The App Store pictures of the app, taken on a 6.9" iPhone simulator by
// store-shots.yml. The screens are the app's own; captions are added later
// (tools/store_shots/).
//
// Every repository is a fake, so the run neither reads nor writes real data.
// The dog photos are CC0 pictures of street dogs in India, none from a user
// (tools/fixtures/store-dogs/README.md). People, names, places and comments
// are made up (App Review guideline 2.3.9).
//
// The runner takes the pictures (.github/scripts/site-shots.sh): the test
// prints `SITE:SHOT <name>` and waits for the answer file.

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
import 'package:pawid/core/camera/camera_shot.dart';
import 'package:pawid/core/env/app_env.dart';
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
import 'package:pawid/data/comments/dog_comment.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/comments/presentation/dog_comments_section.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/dog_profile/presentation/breed_knowledge_block.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/register/presentation/add_dog_photos_page.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/main.dart';

import '../test/fakes/fake_board_repository.dart';
import '../test/fakes/fake_comments_repository.dart';
import '../test/fakes/fake_confirmation_repository.dart';

const _me = AppUser(uid: 'store-me', displayName: 'Asha');

// Bengali Market, New Delhi: a place on the map, not where the dogs live.
const _lat = 28.6293, _lon = 77.2335;

typedef _Sample = ({
  String id,
  String name,
  String sex,
  String age,
  String area,
  String notes,
  List<String> traits,
  double dLat,
  double dLon,
  int photos,
});

// Where they stand is chosen for the walk picture: no name is under a zoom
// button, and no dog is cut off at the bottom of the map.
const _samples = <_Sample>[
  (
    id: 'biscuit',
    name: 'Biscuit',
    sex: 'male',
    age: 'adult',
    area: 'Bengali Market',
    notes: 'Waits by the bakery gate in the morning. Shy at first, then '
        'follows you to the corner.',
    traits: ['friendly', 'food-loving'],
    dLat: 0.0009,
    dLon: -0.0012,
    photos: 2,
  ),
  (
    id: 'kalu',
    name: 'Kalu',
    sex: 'male',
    age: 'adult',
    area: 'Bengali Market',
    notes: 'Lives in the park behind the shops.',
    traits: ['playful', 'friendly'],
    dLat: -0.0014,
    dLon: 0.0008,
    photos: 3,
  ),
  (
    id: 'moti',
    name: 'Moti',
    sex: 'male',
    age: 'senior',
    area: 'Tansen Marg',
    notes: 'Sleeps most of the day.',
    traits: ['keeps-distance'],
    dLat: 0.0021,
    dLon: 0.0013,
    photos: 2,
  ),
  (
    id: 'laali',
    name: 'Laali',
    sex: 'female',
    age: 'adult',
    area: 'Babar Road',
    notes: 'Guards the blue gate.',
    traits: ['shy'],
    dLat: -0.0005,
    dLon: -0.0024,
    photos: 1,
  ),
  (
    id: 'sheru',
    name: 'Sheru',
    sex: 'male',
    age: 'adult',
    area: 'Tansen Marg',
    notes: 'Follows the milk van.',
    traits: ['playful'],
    dLat: 0.0009,
    dLon: 0.0025,
    photos: 1,
  ),
  (
    id: 'chai',
    name: 'Chai',
    sex: 'female',
    age: 'adult',
    area: 'Todar Mal Road',
    notes: 'Found near the tea stall.',
    traits: ['friendly', 'shy'],
    dLat: -0.0016,
    dLon: -0.0010,
    photos: 1,
  ),
];

/// Every photo by file name without `.jpg`, given by the runner.
late final Map<String, Uint8List> _jpegs;
String _b64(String name) => base64Encode(_jpegs[name]!);

/// The dog page shows the first six characters of the id, as on a real dog.
const _codes = {
  'biscuit': 'k7rq2x',
  'kalu': 'm3tw9d',
  'moti': 'b8hn4v',
  'laali': 'r2fy6c',
  'sheru': 'w5jk8p',
  'chai': 'd9xg3t',
};
String _dogId(String sample) => '${_codes[sample]}-$sample';

final List<Dog> _dogs = [
  for (final (i, s) in _samples.indexed)
    Dog(
      id: _dogId(s.id),
      name: s.name,
      status: 'active',
      sex: s.sex,
      ageBand: s.age,
      earNotch: 'no',
      collar: 'no',
      temperamentTags: s.traits,
      notes: s.notes,
      // Asha added the first two; the others came from other people.
      registeredBy: i < 2 ? _me.uid : 'store-p$i',
      areaLabel: s.area,
      city: 'New Delhi',
      homeSource: 'area',
      approxGeohash:
          encodeGeohash(_lat + s.dLat, _lon + s.dLon, precision: 5),
      kind: DogKind.street,
      breedLabel: 'indie',
      photoBase64: _b64('${s.id}-1'),
      primaryPhotoId: '${s.id}-1',
      createdAt: DateTime.now().subtract(Duration(days: 4 + 6 * i)),
    ),
];

class _Dogs implements DogRepository {
  @override
  Stream<List<Dog>> watchDogs() => Stream.value(_dogs);
  @override
  Future<Dog?> getDog(String id) async =>
      _dogs.where((d) => d.id == id).firstOrNull;
  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) {
    final s = _samples.firstWhere((s) => _dogId(s.id) == dogId);
    return Stream.value([
      for (var i = 1; i <= s.photos; i++)
        DogPhotoDoc(
          id: '${s.id}-$i',
          type: 'body',
          uploadedBy: _dogs.firstWhere((d) => d.id == dogId).registeredBy,
          inlineData: _b64('${s.id}-$i'),
          createdAt: DateTime.now().subtract(Duration(days: 4, minutes: i)),
        ),
    ]);
  }

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);
  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      Stream.value([for (final d in _dogs) if (d.registeredBy == uid) d]);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the store shots never write dogs');
}

class _Pins implements MapPinRepository {
  final _pins = [
    for (final s in _samples)
      MapPin(
        dogId: _dogId(s.id),
        cell: encodeGeohash(_lat + s.dLat, _lon + s.dLon,
            precision: DogKind.street.pinPrecision),
        kind: DogKind.street,
        name: s.name,
        seenAt: DateTime.now().subtract(const Duration(days: 1)),
        thumb: _b64('${s.id}-thumb'),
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
      throw UnsupportedError('the store shots never write pins');
}

class _Here implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.granted;
  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      (lat: _lat, lon: _lon);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the store shots never pin a dog');
}

class _Users implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}
  @override
  Future<String?> displayNameOf(String uid) async => switch (uid) {
        'store-me' => _me.displayName,
        'store-p2' => 'Kabir',
        'store-p3' => 'Meera',
        'store-p4' => 'Rohan',
        _ => 'Ishita',
      };
  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

class _Age implements AgeConfirmationRepository {
  @override
  Future<bool> hasConfirmed(String uid) async => true;
  @override
  Future<void> confirm(String uid) async {}
}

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
    BoardRow(uid: 'store-p2', score: _score('Kabir', 95, 9, 5)),
    BoardRow(uid: 'store-p3', score: _score('Meera', 70, 8, 3)),
    BoardRow(uid: _me.uid, score: _score('Asha', 55, 5, 3)),
    BoardRow(uid: 'store-p4', score: _score('Rohan', 40, 4, 2)),
    BoardRow(uid: 'store-p5', score: _score('Ishita', 25, 3, 1)),
    BoardRow(uid: 'store-p6', score: _score('Dev', 15, 3, 0)),
  ],
  mine: _score('Asha', 55, 5, 3),
  dogs: [
    for (final (i, s) in _samples.indexed)
      DogScore(
          dogId: _dogId(s.id),
          name: s.name,
          scans: 40 - 6 * i,
          weekKey: _week,
          weekScans: 12 - 2 * i),
  ],
);

DogComment _comment(String id, String who, String body, Duration ago) =>
    DogComment(
      id: id,
      body: body,
      authorId: 'store-$id',
      authorName: who,
      createdAt: DateTime.now().subtract(ago),
    );
final _comments = [
  _comment('p2', 'Kabir', 'Saw him by the bakery at eight. He looks well.',
      const Duration(hours: 3)),
  _comment('p3', 'Meera', 'He had a small limp last week. It is gone now.',
      const Duration(days: 1)),
  _comment('p4', 'Rohan', 'He sleeps under the blue scooter when it rains.',
      const Duration(days: 2)),
  _comment('p5', 'Ishita', 'He came up to me today and let me scratch his chest.',
      const Duration(days: 3)),
  _comment('p6', 'Dev', 'The bakery puts water out for him at noon.',
      const Duration(days: 5)),
];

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
        policyDateProvider.overrideWithValue(kPolicyDatePlaceholder),
        confirmationRepositoryProvider
            .overrideWithValue(FakeConfirmationRepository()),
        commentsRepositoryProvider
            .overrideWithValue(FakeCommentsRepository(comments: _comments)),
      ],
      child: child,
    );

/// One screen on its own, on the notebook page, for the moments the app only
/// reaches through the camera or the AI service.
Widget _alone(Widget page, {bool bar = false}) => _scope(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      builder: (context, child) =>
          NotebookPaper(child: child ?? const SizedBox.shrink()),
      home: Scaffold(
        appBar: bar ? AppBar() : null,
        body: SafeArea(child: page),
      ),
    ));

const _metres = <String, double>{
  'biscuit': 150,
  'kalu': 170,
  'laali': 240,
  'sheru': 250,
  'moti': 270,
  'chai': 300,
};

/// After a scan of Kalu: the dogs that live nearby, and "New dog".
Widget _pick() => _alone(
    ScanResultView(
      photo: _jpegs['kalu-2']!,
      result: ScanResult(
        outcome: ScanOutcome.noMatch,
        round: PickRound(
          offer: PickOffer(
            area: {
              for (final s in _samples)
                _dogId(s.id): (score: 0, breedAgreement: null),
            },
            candidates: const [],
            modelId: 'store',
            topDogId: null,
            topScore: 0,
            ticket: ConfirmationTicket(
              scanId: 'store',
              crop: _jpegs['kalu-2']!,
              breedTop3: const [],
              pipelineVersion: 'store',
            ),
          ),
          // Nearest first, as the app orders them.
          options: [
            for (final id in _metres.keys)
              _dogs.firstWhere((d) => d.id == _dogId(id)),
          ],
          metres: {
            for (final m in _metres.entries) _dogId(m.key): m.value,
          },
        ),
      ),
      onReset: () {},
    ),
    bar: true);

/// Add dog's first page with three photos of one dog in it.
Widget _addDog() => _scope(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      builder: (context, child) =>
          NotebookPaper(child: child ?? const SizedBox.shrink()),
      home: AddDogPhotosPage(
        initial: [
          for (var i = 1; i <= 3; i++)
            CameraShot(bytes: _jpegs['kalu-$i']!, source: ShotSource.camera),
        ],
        onNext: (_) {},
        onCancel: () {},
      ),
    ));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    configureNotebookFonts();
    // Some providers build Firebase objects even when nothing reads data.
    await Firebase.initializeApp(
        options: firebaseOptionsFor(EnvConfig.fromEnvironment().env));
  });

  testWidgets('store shots', (tester) async {
    // Real time passes here; pumpAndSettle would wait forever on the map.
    Future<bool> until(bool Function() done, {int ms = 20000}) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (!done() && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return done();
    }

    Future<void> wait(int ms) => until(() => false, ms: ms);

    final tmp = (await getTemporaryDirectory()).path;
    final missed = <String>[];

    Future<void> ask(String what) async {
      final key = what.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
      final answer = File('$tmp/site-$key');
      if (answer.existsSync()) answer.deleteSync();
      // ignore: avoid_print
      print('SITE:$what');
      if (!await until(answer.existsSync, ms: 30000)) missed.add(what);
    }

    Future<void> shot(String name, {int settle = 3000}) async {
      await wait(settle);
      await ask('SHOT $name');
    }

    // One picture that breaks must not cost the others.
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

    await ask('PHOTOS');
    _jpegs = {
      for (final f in Directory('$tmp/shots-photos').listSync())
        if (f is File && f.path.endsWith('.jpg'))
          f.uri.pathSegments.last.replaceAll('.jpg', ''): f.readAsBytesSync(),
    };
    expect(_jpegs.keys, containsAll([
      for (final s in _samples) ...[
        '${s.id}-thumb',
        for (var i = 1; i <= s.photos; i++) '${s.id}-$i',
      ],
    ]));

    await ask('GRANT location');
    await ask('NIGHT off');
    await tester.pumpWidget(_scope(const PawIdApp()));
    await wait(3000);

    // Shows a part of the open dog page, below the app bar.
    Future<void> showPart(Type part) async {
      // The page builds its parts as they come near the screen.
      final page = find.descendant(
          of: find.byType(DogProfileScreen),
          matching: find.byWidgetPredicate((w) =>
              w is Scrollable && w.axisDirection == AxisDirection.down));
      for (var i = 0; i < 40 && find.byType(part).evaluate().isEmpty; i++) {
        final at = tester.state<ScrollableState>(page.first).position;
        at.jumpTo(at.pixels + 200);
        await wait(100);
      }
      await Scrollable.ensureVisible(tester.element(find.byType(part).last),
          alignment: 0.02);
      await wait(800);
    }

    await section('dog', () async {
      router().go('/my-dogs');
      await wait(1000);
      unawaited(router().push('/dog/${_dogId('biscuit')}'));
      await shot('1-dog', settle: 4000);
    });
    await section('advice', () async {
      await showPart(BreedKnowledgeBlock);
      await shot('6-advice');
    });
    await section('comments', () async {
      await showPart(DogCommentsSection);
      await shot('7-comments');
      router().pop();
      await wait(800);
    });

    // The Android emulator draws its map in software, so it takes far longer.
    final slow = Platform.isAndroid ? 30000 : 0;
    await section('map', () async {
      router().go('/map');
      await shot('3-map', settle: 15000 + slow);
    });
    await section('walk', () async {
      // The pins are drawn by the phone's own map, which a test can't tap.
      void open(String id) => tester
          .widget<DogMapView>(find.byType(DogMapView))
          .props
          .onPinTap(id);
      for (final id in ['laali', 'biscuit', 'moti', 'sheru']) {
        open(_dogId(id));
        await wait(1500);
        await tester.tap(find.byKey(const Key('walk-toggle')));
        await wait(700);
      }
      await tester.tap(find.byTooltip('Close').last);
      await wait(1200);
      await tester.tap(find.text('Plan the walk'));
      await shot('5-walk', settle: 6000 + slow);
    });

    await section('board', () async {
      router().go('/you');
      await shot('8-board', settle: 4000);
    });

    await section('pick', () async {
      await tester.pumpWidget(_pick());
      await shot('2-pick', settle: 4000);
    });
    await section('add', () async {
      await tester.pumpWidget(_addDog());
      await shot('4-add', settle: 4000);
    });

    expect(missed, isEmpty, reason: 'pictures not taken: $missed');
  });
}
