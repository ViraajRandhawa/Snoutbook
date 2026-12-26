import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/camera/camera_session.dart';
import 'package:pawid/core/camera/dog_library.dart';
import 'package:pawid/core/camera/snout_camera.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/images/dog_vision.dart';
import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/scan/application/pick_round.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/fake_comments_repository.dart';
import '../../fakes/small_phone.dart';
import '../../fakes/spoken.dart';

/// A scan on the real screen, with only a part of the dogs around it read.
/// "Which dog?" said nothing about the rest, and "New dog" then gives a dog
/// who has a page a second one (sb49, reading #348).

const _lat = 12.9716;
const _lon = 77.5946;

/// The square north of the scan's own.
const _nextLat = _lat + 0.044;

const _words =
    'We couldn’t load all the dogs around here, so this one may be missing.';

// A 1x1 PNG, so the photo decodes like a real one.
final _photo = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

Dog _dog(String name) => Dog(
      id: name,
      name: name,
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'alice',
    );

MapPin _pin(String name, {double lat = _lat}) => MapPin(
      dogId: name,
      cell: encodeGeohash(lat, _lon, precision: kPinPrecision),
      kind: DogKind.street,
      name: name,
      seenAt: DateTime.now(),
    );

/// What can't be read: a square, by the dog in it, or all nine.
enum _Down { nothing, kalu, bruno, all }

/// Bruno lives here, Kalu in the next square.
class _Pins implements MapPinRepository {
  _Pins(this.down);

  _Down down;

  /// When set, the reads wait for it.
  Future<void>? hold;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
    await hold;
    final here = [
      for (final pin in [_pin('Bruno'), _pin('Kalu', lat: _nextLat)])
        if (pin.cell.startsWith(prefix)) pin,
    ];
    if (down == _Down.all ||
        here.any((p) => p.name.toLowerCase() == down.name)) {
      throw StateError('offline');
    }
    return here;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Any dogs, and by name the ones whose square can't be read (sb49).
class _Town extends _Pins {
  _Town(this.pins, this.unread) : super(_Down.nothing);

  final List<MapPin> pins;
  Set<String> unread;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
    await hold;
    final here = [
      for (final pin in pins)
        if (pin.cell.startsWith(prefix)) pin,
    ];
    if (here.any((p) => unread.contains(p.name))) throw StateError('offline');
    return here;
  }
}

/// The person's own dogs don't answer at all: a weak signal, no error (sb49).
class _NoAnswer extends _Dogs {
  @override
  Stream<List<Dog>> watchMyDogs(String uid) =>
      StreamController<List<Dog>>().stream;
}

/// The profile's name comes when [hold] is done (sb49).
class _SlowName implements UserRepository {
  final hold = Completer<void>();

  @override
  Future<String?> displayNameOf(String uid) async {
    await hold.future;
    return 'Meera';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Dogs implements DogRepository {
  @override
  Future<Dog?> getDog(String dogId) async => _dog(dogId);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  /// Photos sent to the service.
  var sent = 0;

  /// Scans a photo from the library, as a person would.
  Future<void> scan(
    WidgetTester tester,
    _Pins pins, {
    DogRepository? dogs,
    UserRepository? users,
    AppUser me = const AppUser(uid: 'me', displayName: 'Meera'),
    Duration wait = Duration.zero,
  }) async {
    sent = 0;
    // High enough for the whole page.
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 1600);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    CameraLock.reset();
    const channel = MethodChannel('plugins.flutter.io/camera');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'CameraInUse'));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final auth = FakeAuthRepository(initialUser: me);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
        dogLibraryProvider.overrideWithValue(FakeDogLibrary()),
        dogRepositoryProvider.overrideWithValue(dogs ?? _Dogs()),
        if (users != null) userRepositoryProvider.overrideWithValue(users),
        dogVisionProvider.overrideWithValue(FakeDogVision()),
        mapPinRepositoryProvider.overrideWithValue(pins),
        metDogsProvider.overrideWithValue((_) async => const {}),
        scanGalleryPickProvider.overrideWithValue(() async => (
              bytes: _photo,
              place: const ScanPlace(lat: _lat, lon: _lon),
            )),
        aiClientProvider.overrideWithValue(AiClient(
          MockClient((request) async {
            if (request.method == 'POST') sent++;
            return http.Response('{}', 200);
          }),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
          auth,
        )),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: const ScanScreen()),
    ));
    // Not pumpAndSettle: the camera page never comes to rest.
    await _pump(tester);
    await tester.ensureVisible(find.text(CameraWords.choosePhoto));
    await tester.tap(find.text(CameraWords.choosePhoto));
    await _pump(tester);
    await tester.pump(wait);
    await _pump(tester);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(sent, 1);
  }

  Future<void> tryAgain(WidgetTester tester) async {
    await tester.tap(find.text('Try again'));
    await _pump(tester);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(sent, 1, reason: 'the scan goes on, it is not a second one');
  }

  Finder tile(String name) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == name);

  /// The timers of the page under the scan end with it.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('a part of the dogs around could not be read: "Which dog?" says '
      'so above them, and Try again brings the rest', (tester) async {
    final semantics = tester.ensureSemantics();
    final pins = _Pins(_Down.kalu);
    await scan(tester, pins);

    expect(tile('Bruno'), findsOneWidget);
    expect(tile('Kalu'), findsNothing);
    expect(find.text(_words), findsOneWidget);
    expect(announced(tester), containsAll(['Which dog?', _words]));
    expect(tester.getBottomLeft(find.text(_words)).dy,
        lessThan(tester.getTopLeft(tile('New dog')).dy));

    pins.down = _Down.nothing;
    await tryAgain(tester);
    expect(tile('Bruno'), findsOneWidget);
    expect(tile('Kalu'), findsOneWidget);
    expect(find.text(_words), findsNothing);
    expect(find.text('Try again'), findsNothing);
    semantics.dispose();
    await close(tester);
  });

  for (final (what, down) in [
    ('the same part fails', _Down.kalu),
    ('another part fails', _Down.bruno),
    ('nothing can be read', _Down.all),
  ]) {
    testWidgets('tried again and $what: the dogs that were there stay',
        (tester) async {
      final pins = _Pins(_Down.kalu);
      await scan(tester, pins);
      pins.down = down;
      await tryAgain(tester);
      expect(tile('Bruno'), findsOneWidget);
      expect(find.text(_words), findsOneWidget);
      // And once more, now with signal.
      pins.down = _Down.nothing;
      await tryAgain(tester);
      expect(tile('Kalu'), findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('an answer given while it reads again is not taken away',
      (tester) async {
    final pins = _Pins(_Down.kalu);
    await scan(tester, pins);
    final read = Completer<void>();
    pins
      ..down = _Down.nothing
      ..hold = read.future;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    // The service gave no ticket, so nothing is saved: Bruno is just shown.
    await tester.tap(tile('Bruno'));
    await _pump(tester);
    read.complete();
    await _pump(tester);
    expect(find.text('Which dog?'), findsNothing);
    expect(find.text('Open page'), findsOneWidget);
    await close(tester);
  });

  // Bruno right here, six dogs in the square north, Moti in the one south.
  List<MapPin> town() => [
        _pin('Bruno'),
        for (var i = 0; i < 6; i++) _pin('N$i', lat: _nextLat + i * 0.0005),
        _pin('Moti', lat: _lat - 0.044),
      ];

  for (final (what, still) in [
    ('everything is read now', <String>{}),
    ('a square far off still fails', {'Moti'}),
  ]) {
    testWidgets('(sb49) six dogs shown, the nearest one not read; tried again '
        'and $what: the nearest one comes', (tester) async {
      final pins = _Town(town(), {'Bruno', 'Moti'});
      await scan(tester, pins);
      for (var i = 0; i < 6; i++) {
        expect(tile('N$i'), findsOneWidget);
      }
      expect(tile('Bruno'), findsNothing);
      expect(find.text(_words), findsOneWidget);
      pins.unread = still;
      await tryAgain(tester);
      expect(tile('Bruno'), findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('(sb49) the list of own dogs never answers: Try again still '
      'reads the squares', (tester) async {
    final pins = _Pins(_Down.kalu);
    await scan(tester, pins,
        dogs: _NoAnswer(), wait: const Duration(seconds: 6));
    expect(tile('Bruno'), findsOneWidget);
    expect(find.text(_words), findsOneWidget);
    pins.down = _Down.nothing;
    await tester.tap(find.text('Try again'));
    await tester.pump(const Duration(seconds: 6));
    await _pump(tester);
    expect(tile('Kalu'), findsOneWidget);
    await close(tester);
  });

  testWidgets('(sb49) a dog tapped, the name still being looked up, then Try '
      'again: the tap on the dog stands', (tester) async {
    final users = _SlowName();
    final pins = _Pins(_Down.kalu);
    await scan(tester, pins, users: users, me: const AppUser(uid: 'me'));
    await tester.tap(tile('Bruno'));
    await tester.pump();
    pins.down = _Down.nothing;
    await tester.tap(find.text('Try again'), warnIfMissed: false);
    await _pump(tester);
    users.hold.complete();
    await _pump(tester);
    expect(find.text('Open page'), findsOneWidget);
    expect(find.text('Which dog?'), findsNothing);
    await close(tester);
  });

  testWidgets('all of them read: nothing about missing dogs', (tester) async {
    await scan(tester, _Pins(_Down.nothing));
    expect(find.text(_words), findsNothing);
    expect(find.text('Try again'), findsNothing);
    await close(tester);
  });

  testWidgets('the words are whole and Try again can be reached on a small '
      'phone at the largest text', (tester) async {
    await scan(tester, _Pins(_Down.kalu));
    smallPhoneLargestText(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(_words));
    await tester.pump(const Duration(milliseconds: 300));
    expectWhole(tester, _words);
    await tester.ensureVisible(find.text('Try again'));
    await tester.pump(const Duration(milliseconds: 300));
    expectWhole(tester, 'Try again');
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    await close(tester);
  });
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
