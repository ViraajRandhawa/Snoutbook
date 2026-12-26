import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/map/application/dog_walk.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/map_attribution.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';
import 'package:pawid/features/shell/application/tab_reset.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart';
import 'package:pawid/core/widgets/notebook/pencil.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/push/push_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../fakes/small_phone.dart';

class _FakeLocation implements MapLocation {
  _FakeLocation(this.result, {this.at = (lat: 12.9716, lon: 77.5946)});

  MapAccess result;
  ({double lat, double lon})? at;
  final asks = <bool>[];

  /// When set, the fix waits for it.
  Completer<void>? fix;

  @override
  Future<MapAccess> access({required bool ask}) async {
    asks.add(ask);
    return result;
  }

  @override
  Future<({double lat, double lon})?> roughPosition() async {
    await fix?.future;
    return at;
  }

  @override
  Future<PinFix> pinCell(DogKind kind) async =>
      const PinFix.problem(PinProblem.vague);
}

class _FakePins implements MapPinRepository {
  _FakePins(this.pins, {this.fails = false});

  final List<MapPin> pins;
  final bool fails;

  /// When set, queries wait for it.
  Completer<void>? gate;
  final asked = <String>[];

  @override
  Future<List<MapPin>> pinsIn(String prefix) async {
    asked.add(prefix);
    final found = [for (final p in pins) if (p.cell.startsWith(prefix)) p];
    if (gate case final gate?) await gate.future;
    if (fails) throw Exception('no network');
    return found;
  }

  // The map screen only reads; the profile's controls write.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

final _now = DateTime.utc(2026, 11, 16, 12);

MapPin _pin(String id, String cell, DogKind kind, {int daysAgo = 1}) {
  final seen = _now.subtract(Duration(days: daysAgo));
  return MapPin(
    dogId: id,
    cell: cell,
    kind: kind,
    name: id,
    seenAt: seen,
    expireAt: kind == DogKind.street ? seen.add(MapPin.lifetime) : null,
  );
}

Dog _dog(String id, {String status = 'active'}) => Dog(
      id: id,
      name: id,
      status: status,
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'owner',
    );

/// Push is there (iOS); nothing here calls it.
class _SomePush implements PushRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  late DogMapProps props;

  /// Set by a test for a signed-in person on a phone with push.
  PushService? push;
  late List<Uri> opened;

  const mapKey = Key('fake-map');

  Future<void> open(
    WidgetTester tester,
    _FakeLocation location, [
    _FakePins? pins,
    Map<String, Dog?> dogs = const {},
  ]) async {
    opened = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mapLocationProvider.overrideWithValue(location),
          mapPinRepositoryProvider.overrideWithValue(pins ?? _FakePins([])),
          // Every dog is active unless a test says otherwise.
          dogByIdProvider.overrideWith(
              (ref, id) async => dogs.containsKey(id) ? dogs[id] : _dog(id)),
          if (push case final p?) ...[
            pushServiceProvider.overrideWithValue(p),
            currentUserProvider.overrideWithValue(
                const AppUser(uid: 'u1', displayName: 'Asha')),
          ],
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: MapScreen(
            clock: () => _now,
            openUrl: (url) async {
              opened.add(url);
              return true;
            },
            sheetBodyBuilder: (dogId, controller) => ListView(
              controller: controller,
              children: [
                Text('profile of $dogId'),
                const SizedBox(height: 2000),
              ],
            ),
            mapBuilder: (p) {
              props = p;
              return const SizedBox.expand(key: mapKey);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  // The visible area: one geohash-5 cell around central Bengaluru.
  MapViewport around(String cell, {double zoom = 15}) {
    final c = decodeGeohash(cell);
    return (
      south: c.south + 0.001,
      west: c.west + 0.001,
      north: c.north - 0.001,
      east: c.east - 0.001,
      zoom: zoom,
    );
  }

  testWidgets('the map has no notifications ask: onboarding asks once (T6)',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    push = PushService(_SomePush(), () async => null);
    addTearDown(() => push = null);
    await open(tester, _FakeLocation(MapAccess.granted));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('push-opt-in')), findsNothing);
  });

  testWidgets('asks for location the first time the map opens',
      (tester) async {
    final location = _FakeLocation(MapAccess.granted);
    await open(tester, location);
    expect(location.asks, [true]);
  });

  testWidgets('location denied: says why and offers Settings',
      (tester) async {
    await open(tester, _FakeLocation(MapAccess.denied));
    expect(find.text('We can’t see where you are'), findsOneWidget);
    expect(find.textContaining('Your location stays on your phone'),
        findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('location denied: the map still opens, over India, no dot (M17)',
      (tester) async {
    final location = _FakeLocation(MapAccess.denied);
    await open(tester, location);
    expect(find.byKey(mapKey), findsOneWidget);
    expect(props.showMe, isFalse);
    expect(props.startZoom, 4);
    final recentre = props.recentre;

    // Allowed after all: the open map flies to the person.
    location.result = MapAccess.granted;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('map-no-location')), findsNothing);
    expect(props.showMe, isTrue);
    expect(props.start, (lat: 12.9716, lon: 77.5946));
    expect(props.recentre, recentre + 1);
  });

  testWidgets('location denied, largest text on a small phone: Settings can be '
      'reached and the map is in view (sb52)', (tester) async {
    smallPhoneLargestText(tester);
    await open(tester, _FakeLocation(MapAccess.denied));
    // The highest strip: no dogs here.
    props.onReady();
    props.onIdle(around('tdr1v'));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    // A bar at the side says there is more below the title.
    expect(
        tester.widget<Scrollbar>(find.descendant(
            of: find.byKey(const Key('map-no-location')),
            matching: find.byType(Scrollbar))).thumbVisibility,
        isTrue);
    // What is left between the strip on the map and the map's credit.
    final credit = tester.getRect(find.byType(MapAttribution));
    final strip = tester
        .getRect(find.text('Register a street dog and it shows up here.'));
    expect(credit.top - strip.bottom, greaterThan(100));
    expect(credit.right, lessThanOrEqualTo(320));
    await tester.ensureVisible(find.text('Open Settings'));
    await tester.pump();
    expect(find.text('Open Settings').hitTestable(), findsOneWidget);
  });

  testWidgets('denied for good: Settings is the only way', (tester) async {
    await open(tester, _FakeLocation(MapAccess.deniedForever));
    expect(find.text('Open Settings'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('location off on the phone says so', (tester) async {
    await open(tester, _FakeLocation(MapAccess.serviceOff));
    expect(find.textContaining('Location is off on this phone'),
        findsOneWidget);
  });

  testWidgets('counts the dogs in view and credits the map', (tester) async {
    final here = encodeGeohash(12.9716, 77.5946, precision: 7);
    final pins = _FakePins([
      _pin('moti', here, DogKind.street),
      _pin('coco', here.substring(0, 6), DogKind.pet),
      _pin('old', here, DogKind.street, daysAgo: 40),
    ]);
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    expect(find.text('LOOKING FOR DOGS…'), findsOneWidget);

    props.onReady();
    props.onIdle(around(here.substring(0, 5)));
    await tester.pump();
    await tester.pump();

    expect(pins.asked, [here.substring(0, 5)]);
    expect(find.text('2 DOGS NEAR YOU'), findsOneWidget);
    expect(props.pins.map((p) => p.dogId), containsAll(['moti', 'coco']));
    expect(find.textContaining('© OpenStreetMap contributors'),
        findsOneWidget);
  });

  testWidgets('the map has a name and points to the list (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, _FakeLocation(MapAccess.granted));
    props.onReady();
    await tester.pump();
    expect(
        find.bySemanticsLabel('Map with dogs. The List button shows the dogs '
            'near you as a list.'),
        findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an empty area says how a dog gets here', (tester) async {
    await open(tester, _FakeLocation(MapAccess.granted));
    props.onReady();
    props.onIdle(around('tdr1v'));
    await tester.pump();
    await tester.pump();
    expect(find.text('NO DOGS HERE YET'), findsOneWidget);
    expect(find.text('Register a street dog and it shows up here.'),
        findsOneWidget);
  });

  testWidgets('dogs that fail to load: one strip on top, the map stays',
      (tester) async {
    await open(
        tester, _FakeLocation(MapAccess.granted), _FakePins([], fails: true));
    props.onReady();
    props.onIdle(around('tdr1v'));
    await tester.pump();
    await tester.pump();
    expect(find.text('COULDN’T LOAD DOGS. ARE YOU OFFLINE?'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byKey(mapKey), findsOneWidget);
    // The map keeps the screen; the strip only covers its top.
    final map = tester.getRect(find.byKey(mapKey));
    expect(tester.getRect(find.text('Try again')).bottom,
        lessThan(map.top + map.height / 4));
  });

  testWidgets('a slow query that fails after the map moved on says nothing',
      (tester) async {
    final pins = _FakePins([], fails: true)..gate = Completer<void>();
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(around('tdr1v'));
    await tester.pump();
    props.onIdle((south: -80, west: -170, north: 80, east: 170, zoom: 1));
    await tester.pump();
    pins.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('ZOOM IN TO SEE DOGS'), findsOneWidget);
  });

  testWidgets('zoomed out to a city, dogs still show from one coarse query',
      (tester) async {
    final here = encodeGeohash(12.9716, 77.5946, precision: 7);
    final pins = _FakePins([_pin('moti', here, DogKind.street)]);
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(around(here.substring(0, 3), zoom: 8));
    await tester.pump();
    await tester.pump();
    expect(pins.asked, [here.substring(0, 3)]);
    expect(props.pins.map((p) => p.dogId), ['moti']);

    // Zooming back in to the street is served from what was loaded.
    props.onIdle(around(here.substring(0, 5)));
    await tester.pump();
    await tester.pump();
    expect(pins.asked, [here.substring(0, 3)]);
    expect(find.text('1 DOG NEAR YOU'), findsOneWidget);
  });

  testWidgets('the whole world on screen asks to zoom in, loads nothing',
      (tester) async {
    final pins = _FakePins([]);
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(
        (south: -80, west: -170, north: 80, east: 170, zoom: 1));
    await tester.pump();
    expect(find.text('ZOOM IN TO SEE DOGS'), findsOneWidget);
    expect(pins.asked, isEmpty);
  });

  testWidgets('waiting for the fix, the strip says so', (tester) async {
    final location = _FakeLocation(MapAccess.granted)..fix = Completer<void>();
    await open(tester, location);
    expect(find.text('FINDING YOU…'), findsOneWidget);

    location.fix!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('FINDING YOU…'), findsNothing);
    expect(find.byKey(mapKey), findsOneWidget);
  });

  testWidgets('moved far from you, the count is of this area, not near you',
      (tester) async {
    // Mumbai, seen from Bengaluru.
    final there = encodeGeohash(19.076, 72.8777, precision: 7);
    final pins = _FakePins([_pin('moti', there, DogKind.street)]);
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(around(there.substring(0, 5)));
    await tester.pump();
    await tester.pump();
    expect(find.text('1 DOG IN THIS AREA'), findsOneWidget);
  });

  testWidgets('no fix yet: opens on all of India', (tester) async {
    await open(tester, _FakeLocation(MapAccess.granted, at: null));
    expect(props.start, (lat: 22.5, lon: 79.0));
    expect(props.startZoom, lessThan(12));
  });

  testWidgets('no fix at first: tapping Map again looks again and goes there, '
      'not to all of India (sb43)', (tester) async {
    final location = _FakeLocation(MapAccess.granted, at: null);
    await open(tester, location);
    expect(props.startZoom, lessThan(12));

    location.at = (lat: 12.9716, lon: 77.5946); // outdoors now
    final before = props.recentre;
    ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
        .read(tabResetProvider.notifier)
        .reset(ShellTab.map);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(props.start, (lat: 12.9716, lon: 77.5946));
    expect(props.startZoom, greaterThan(12));
    expect(props.recentre, greaterThan(before));
  });

  group('tapping a pin', () {
    Future<void> openWithMoti(WidgetTester tester) async {
      final here = encodeGeohash(12.9716, 77.5946, precision: 7);
      await open(tester, _FakeLocation(MapAccess.granted),
          _FakePins([_pin('moti', here, DogKind.street)]));
      props.onReady();
      props.onIdle(around(here.substring(0, 5)));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('opens the profile in a sheet over the map, map untouched',
        (tester) async {
      await openWithMoti(tester);
      final before = props;
      props.onPinTap('moti');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dog-sheet')), findsOneWidget);
      expect(find.text('moti'), findsOneWidget); // the pin's name, at once
      expect(find.text('profile of moti'), findsOneWidget);
      expect(find.text('Open full profile'), findsOneWidget);
      expect(props.selected, 'moti');
      expect(props.pins, same(before.pins));
      expect(props.start, before.start);
    });

    testWidgets('drags up and scrolls the profile', (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      final peekTop = tester.getTopLeft(find.text('moti')).dy;

      await tester.drag(find.text('profile of moti'), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('moti')).dy, lessThan(peekTop));
    });

    testWidgets('a swipe down closes it', (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      await tester.fling(find.text('moti'), const Offset(0, 500), 2000);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(props.selected, isNull);
    });

    testWidgets('a fast swipe up never closes it or takes it off screen',
        (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      await tester.fling(find.text('moti'), const Offset(0, -500), 5000);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsOneWidget);
      expect(props.selected, 'moti');
      final top = tester.getTopLeft(find.text('moti')).dy;
      expect(top, greaterThan(0), reason: 'still on screen');
    });

    testWidgets('tapping Map again closes the sheet and flies home',
        (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      final before = props.recentre;
      ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
          .read(tabResetProvider.notifier)
          .reset(ShellTab.map);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(props.selected, isNull);
      expect(props.recentre, before + 1);

      // Another tab's reset leaves the map alone.
      ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
          .read(tabResetProvider.notifier)
          .reset(ShellTab.scan);
      await tester.pumpAndSettle();
      expect(props.recentre, before + 1);
    });

    testWidgets('the close button and Back close it, the map stays',
        (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      // R9-10: the close mark is drawn in pencil.
      final close = tester.widget<PencilGlyphIcon>(find.descendant(
          of: find.byTooltip('Close'),
          matching: find.byType(PencilGlyphIcon)));
      expect(close.glyph, PencilGlyph.close);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsNothing);

      props.onPinTap('moti');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(find.byType(MapScreen), findsOneWidget);
    });
  });

  testWidgets('a dog added while a query was out: its older answer is dropped '
      '(sb49)', (tester) async {
    final here = encodeGeohash(12.9716, 77.5946, precision: 7);
    final slow = Completer<void>();
    final pins = _FakePins([_pin('moti', here, DogKind.street)])..gate = slow;
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(around(here.substring(0, 5)));
    await tester.pump();

    pins
      ..gate = null
      ..pins.add(_pin('bruno', here, DogKind.street));
    ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
        .read(pinCacheProvider)
        .changed('bruno');
    await tester.pumpAndSettle();
    expect(props.pins.map((p) => p.dogId), containsAll(['moti', 'bruno']));

    slow.complete();
    await tester.pumpAndSettle();
    expect(props.pins.map((p) => p.dogId), containsAll(['moti', 'bruno']));
    expect(pins.asked, hasLength(2));
  });

  testWidgets('a dog switched off the map leaves the walk too (sb49)',
      (tester) async {
    final here = encodeGeohash(12.9716, 77.5946, precision: 7);
    final pins = _FakePins([_pin('moti', here, DogKind.street)]);
    await open(tester, _FakeLocation(MapAccess.granted), pins);
    props.onReady();
    props.onIdle(around(here.substring(0, 5)));
    await tester.pumpAndSettle();
    props.onPinTap('moti');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to walk'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('walk-card')), findsOneWidget);

    pins.pins.clear();
    ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
        .read(pinCacheProvider)
        .changed('moti', off: true);
    await tester.pumpAndSettle();
    expect(props.pins, isEmpty);
    expect(find.byKey(const Key('walk-card')), findsNothing);
    expect(find.byKey(const Key('dog-sheet')), findsOneWidget,
        reason: 'the page it was switched off on stays open');
  });

  group('a dog that is no longer active', () {
    final here = encodeGeohash(12.9716, 77.5946, precision: 7);

    Future<void> openWith(WidgetTester tester, Dog? moti) async {
      await open(
        tester,
        _FakeLocation(MapAccess.granted),
        _FakePins([
          _pin('moti', here, DogKind.street),
          _pin('bruno', here, DogKind.street),
        ]),
        {'moti': moti},
      );
      props.onReady();
      props.onIdle(around(here.substring(0, 5)));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('archived since the pins loaded: tapping it takes it off',
        (tester) async {
      await openWith(tester, _dog('moti', status: 'archived'));
      expect(props.pins.map((p) => p.dogId), containsAll(['moti', 'bruno']));
      props.onPinTap('moti');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(props.pins.map((p) => p.dogId), ['bruno']);
      expect(find.text('moti isn’t on the map any more.'), findsOneWidget);
    });

    testWidgets('deleted for good (no dog at all): the same', (tester) async {
      await openWith(tester, null);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(props.pins.map((p) => p.dogId), ['bruno']);
    });

    testWidgets('removed elsewhere in the app: pin, sheet and walk stop go',
        (tester) async {
      await openWith(tester, _dog('moti'));
      props.onPinTap('moti');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to walk'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('walk-card')), findsOneWidget);

      ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
          .read(pinCacheProvider)
          .forget('moti');
      await tester.pumpAndSettle();
      expect(props.pins.map((p) => p.dogId), ['bruno']);
      expect(find.byKey(const Key('dog-sheet')), findsNothing);
      expect(find.byKey(const Key('walk-card')), findsNothing);
    });

    testWidgets('restored: the pin is back without moving the map (sb49)',
        (tester) async {
      await openWith(tester, _dog('moti'));
      final cache =
          ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
              .read(pinCacheProvider);
      cache.forget('moti');
      await tester.pumpAndSettle();
      expect(props.pins.map((p) => p.dogId), ['bruno']);

      cache.remember('moti');
      await tester.pumpAndSettle();
      expect(props.pins.map((p) => p.dogId), containsAll(['moti', 'bruno']));
    });
  });

  group('the dog walk', () {
    const me = (lat: 12.9716, lon: 77.5946);
    final near = encodeGeohash(12.9730, 77.5950, precision: 7);
    final far = encodeGeohash(12.9790, 77.5990, precision: 7);
    final pet = encodeGeohash(12.9750, 77.5900, precision: 6);

    Future<void> openWalk(WidgetTester tester, {List<MapPin>? pins}) async {
      await open(
        tester,
        _FakeLocation(MapAccess.granted, at: me),
        _FakePins(pins ??
            [
              _pin('far', far, DogKind.street),
              _pin('near', near, DogKind.street),
              _pin('kiwi', pet, DogKind.pet),
            ]),
      );
      props.onReady();
      props.onIdle(around(near.substring(0, 5)));
      await tester.pump();
      await tester.pump();
    }

    Future<void> add(WidgetTester tester, String id) async {
      props.onPinTap(id);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('walk-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }

    testWidgets('the picked dogs are still there after a look at the list '
        '(sb52)', (tester) async {
      await openWalk(tester);
      await add(tester, 'far');
      await add(tester, 'near');
      expect(find.text('DOG WALK · 2 DOGS'), findsOneWidget);

      // The List button puts another page in the map's place.
      final map = tester.widget<MapScreen>(find.byType(MapScreen));
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(nav.pushReplacement<void, void>(
          MaterialPageRoute(builder: (_) => const Scaffold())));
      await tester.pumpAndSettle();
      expect(find.byType(MapScreen), findsNothing);
      unawaited(nav.pushReplacement<void, void>(
          MaterialPageRoute(builder: (_) => map)));
      await tester.pumpAndSettle();
      expect(find.text('DOG WALK · 2 DOGS'), findsOneWidget);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('walk-card')), findsNothing);
    });

    testWidgets('pick dogs, plan from where you are, open in Apple Maps',
        (tester) async {
      await openWalk(tester);
      await add(tester, 'far');
      expect(find.text('DOG WALK · 1 DOG'), findsOneWidget);
      expect(props.walk, isNull);
      await add(tester, 'near');
      expect(find.text('DOG WALK · 2 DOGS'), findsOneWidget);

      await tester.tap(find.text('Plan the walk'));
      await tester.pumpAndSettle();
      final walk = props.walk!;
      expect(walk.start, me);
      expect(walk.stops.map((s) => s.dogId), ['near', 'far']);
      expect(find.byKey(const Key('walk-summary')), findsOneWidget);
      expect(find.textContaining('on foot'), findsOneWidget);
      expect(find.textContaining('100 m circle around it'), findsOneWidget);

      await tester.tap(find.text('Open in Apple Maps'));
      await tester.pump();
      expect(opened.single.host, 'maps.apple.com');
      expect(opened.single.queryParameters['mode'], 'walking');
      expect(opened.single.queryParameters.containsKey('source'), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    test('a walk too long for Google Maps in a browser needs its app', () {
      expect(walkLaunchMode(4, apple: false), LaunchMode.externalApplication);
      expect(walkLaunchMode(5, apple: false),
          LaunchMode.externalNonBrowserApplication);
      expect(walkLaunchMode(10, apple: true), LaunchMode.externalApplication);
    });

    testWidgets('Android: the walk opens in Google Maps', (tester) async {
      await openWalk(tester);
      await add(tester, 'near');
      await tester.tap(find.text('Walk to this dog'));
      await tester.pumpAndSettle();
      expect(find.text('Open in Apple Maps'), findsNothing);
      await tester.tap(find.text('Open in Google Maps'));
      await tester.pump();
      expect(opened.single.host, 'www.google.com');
      expect(opened.single.queryParameters['travelmode'], 'walking');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a stop moved on this phone, then made a pet: the walk follows '
        '(sb49)', (tester) async {
      final pins = [_pin('near', near, DogKind.street)];
      await openWalk(tester, pins: pins);
      await add(tester, 'near');
      await tester.tap(find.text('Walk to this dog'));
      await tester.pumpAndSettle();
      expect(props.walk!.stops.single.at, WalkStop.fromPin(pins.single).at);

      final cache =
          ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
              .read(pinCacheProvider);
      pins[0] = _pin('near', far, DogKind.street);
      cache.changed('near');
      await tester.pumpAndSettle();
      expect(props.walk!.stops.single.at, WalkStop.fromPin(pins.single).at);

      pins[0] = _pin('near', pet, DogKind.pet);
      cache.changed('near');
      await tester.pumpAndSettle();
      expect(props.walk, isNull);
      expect(find.byKey(const Key('walk-card')), findsNothing);
    });

    testWidgets('taking a dog off replans; Clear ends the walk',
        (tester) async {
      await openWalk(tester);
      await add(tester, 'far');
      await add(tester, 'near');
      await tester.tap(find.text('Plan the walk'));
      await tester.pumpAndSettle();

      props.onPinTap('near');
      await tester.pumpAndSettle();
      expect(find.text('On your walk · take off'), findsOneWidget);
      await tester.tap(find.byKey(const Key('walk-toggle')));
      await tester.pumpAndSettle();
      expect(props.walk!.stops.map((s) => s.dogId), ['far']);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(props.walk, isNull);
      expect(find.byKey(const Key('walk-card')), findsNothing);
    });

    testWidgets('pets aren’t walk stops', (tester) async {
      await openWalk(tester);
      props.onPinTap('kiwi');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('walk-toggle')), findsNothing);
      expect(find.textContaining('Pets aren’t walk stops'), findsOneWidget);
    });

    testWidgets('no fix: the walk starts at the first dog and says so',
        (tester) async {
      await open(
        tester,
        _FakeLocation(MapAccess.granted, at: null),
        _FakePins([_pin('near', near, DogKind.street)]),
      );
      props.onReady();
      props.onIdle(around(near.substring(0, 5)));
      await tester.pump();
      await tester.pump();
      await add(tester, 'near');
      await tester.tap(find.text('Walk to this dog'));
      await tester.pumpAndSettle();
      expect(props.walk!.stops.single.dogId, 'near');
      expect(find.textContaining('as we couldn’t find you'), findsOneWidget);
    });

    testWidgets('a walk takes up to $kMaxWalkStops dogs', (tester) async {
      final ids = [for (var i = 0; i <= kMaxWalkStops; i++) 'dog$i'];
      await openWalk(tester, pins: [
        for (var i = 0; i < ids.length; i++)
          _pin(ids[i],
              encodeGeohash(12.9716 + i * 0.001, 77.5946, precision: 7),
              DogKind.street),
      ]);
      for (final id in ids) {
        await add(tester, id);
      }
      expect(find.text('DOG WALK · $kMaxWalkStops DOGS'), findsOneWidget);
      expect(find.textContaining('A walk takes up to'), findsOneWidget);
    });
  });
}
