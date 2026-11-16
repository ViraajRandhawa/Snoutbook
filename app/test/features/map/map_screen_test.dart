import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';

class _FakeLocation implements MapLocation {
  _FakeLocation(this.result, {this.at = (lat: 12.9716, lon: 77.5946)});

  MapAccess result;
  final ({double lat, double lon})? at;
  final asks = <bool>[];

  @override
  Future<MapAccess> access({required bool ask}) async {
    asks.add(ask);
    return result;
  }

  @override
  Future<({double lat, double lon})?> roughPosition() async => at;

  @override
  Future<PinFix> pinCell(DogKind kind) async =>
      const PinFix.problem(PinProblem.vague);
}

class _FakePins implements MapPinRepository {
  _FakePins(this.pins);

  final List<MapPin> pins;
  final asked = <String>[];

  @override
  Future<List<MapPin>> pinsIn(String prefix) async {
    asked.add(prefix);
    return [for (final p in pins) if (p.cell.startsWith(prefix)) p];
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

void main() {
  late DogMapProps props;

  Future<void> open(
    WidgetTester tester,
    _FakeLocation location, [
    _FakePins? pins,
  ]) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mapLocationProvider.overrideWithValue(location),
          mapPinRepositoryProvider.overrideWithValue(pins ?? _FakePins([])),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: MapScreen(
            clock: () => _now,
            sheetBodyBuilder: (dogId, controller) => ListView(
              controller: controller,
              children: [
                Text('profile of $dogId'),
                const SizedBox(height: 2000),
              ],
            ),
            mapBuilder: (p) {
              props = p;
              return const SizedBox.expand();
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

  testWidgets('no fix yet: opens on all of India', (tester) async {
    await open(tester, _FakeLocation(MapAccess.granted, at: null));
    expect(props.start, (lat: 22.5, lon: 79.0));
    expect(props.startZoom, lessThan(12));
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

    testWidgets('the close button and Back close it, the map stays',
        (tester) async {
      await openWithMoti(tester);
      props.onPinTap('moti');
      await tester.pumpAndSettle();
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
}
