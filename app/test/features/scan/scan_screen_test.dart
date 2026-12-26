import 'dart:convert';
import 'dart:typed_data';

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
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/scan/application/pick_round.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Bruno lives here, Kalu in the next square, which can't be read while
/// [weak].
class _Pins implements MapPinRepository {
  _Pins({required this.weak});

  bool weak;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async {
    final next = _pin('Kalu', lat: _nextLat);
    if (weak && next.cell.startsWith(prefix)) throw StateError('offline');
    return [
      for (final pin in [_pin('Bruno'), next])
        if (pin.cell.startsWith(prefix)) pin,
    ];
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
  /// Scans a photo from the library, as a person would.
  Future<FakeDogVision> scan(WidgetTester tester, _Pins pins) async {
    SharedPreferences.setMockInitialValues({});
    CameraLock.reset();
    const channel = MethodChannel('plugins.flutter.io/camera');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'CameraInUse'));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final vision = FakeDogVision();
    final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'me', displayName: 'Meera'));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        dogLibraryProvider.overrideWithValue(FakeDogLibrary()),
        dogRepositoryProvider.overrideWithValue(_Dogs()),
        dogVisionProvider.overrideWithValue(vision),
        mapPinRepositoryProvider.overrideWithValue(pins),
        metDogsProvider.overrideWithValue((_) async => const {}),
        scanGalleryPickProvider.overrideWithValue(() async => (
              bytes: _photo,
              place: const ScanPlace(lat: _lat, lon: _lon),
            )),
        aiClientProvider.overrideWithValue(AiClient(
          MockClient((_) async => http.Response('', 500)),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: ''),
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
    expect(find.text('Which dog?'), findsOneWidget);
    return vision;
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
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 1600);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final pins = _Pins(weak: true);
    final vision = await scan(tester, pins);

    expect(tile('Bruno'), findsOneWidget);
    expect(tile('Kalu'), findsNothing);
    expect(find.text(_words), findsOneWidget);
    expect(announced(tester), containsAll(['Which dog?', _words]));
    expect(tester.getBottomLeft(find.text(_words)).dy,
        lessThan(tester.getTopLeft(tile('New dog')).dy));

    pins.weak = false;
    await tester.tap(find.text('Try again'));
    await _pump(tester);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(tile('Bruno'), findsOneWidget);
    expect(tile('Kalu'), findsOneWidget);
    expect(find.text(_words), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(vision.calls, [_photo, _photo], reason: 'the same photo again');
    semantics.dispose();
    await close(tester);
  });

  testWidgets('still no better: it says so again', (tester) async {
    await scan(tester, _Pins(weak: true));
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await _pump(tester);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(find.text(_words), findsOneWidget);
    await close(tester);
  });

  testWidgets('all of them read: nothing about missing dogs', (tester) async {
    await scan(tester, _Pins(weak: false));
    expect(find.text(_words), findsNothing);
    expect(find.text('Try again'), findsNothing);
    await close(tester);
  });

  testWidgets('the words are whole and Try again can be reached on a small '
      'phone at the largest text', (tester) async {
    await scan(tester, _Pins(weak: true));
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
