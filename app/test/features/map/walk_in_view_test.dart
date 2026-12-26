import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/map/application/dog_walk.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/map_screen.dart';
import 'package:pawid/features/map/presentation/pin_images.dart';

/// The real MapLibre plugin up to its method channel, without the phone's view.
class _Platform extends MapLibreMethodChannel {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) =>
      _View(onPlatformViewCreated);
}

class _View extends StatefulWidget {
  const _View(this.created);

  final void Function(int) created;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  @override
  void initState() {
    super.initState();
    widget.created(0);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Location implements MapLocation {
  _Location({required this.on});

  final bool on;

  @override
  Future<MapAccess> access({required bool ask}) async =>
      on ? MapAccess.granted : MapAccess.denied;

  @override
  Future<({double lat, double lon})?> roughPosition() async =>
      on ? (lat: 12.9716, lon: 77.5946) : null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Pins implements MapPinRepository {
  _Pins(this.pins);

  final List<MapPin> pins;

  @override
  Future<List<MapPin>> pinsIn(String prefix) async =>
      [for (final p in pins) if (p.cell.startsWith(prefix)) p];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const _channel = MethodChannel('plugins.flutter.io/maplibre_gl_0');

/// The tab bar under the map in the app.
const _tabs = 84.0;

/// What the map keeps free around a planned walk: every stop stands in the part
/// of the map you can see, below the card, whatever its height (sb50).
void main() {
  final now = DateTime.utc(2026, 12, 25, 12);

  for (final (phone, size, statusBar) in [
    ('6.9" iPhone', const Size(440, 956), 62.0),
    ('6.1" iPhone', const Size(393, 852), 59.0),
    ('iPhone SE', const Size(375, 667), 20.0),
  ]) {
    for (final (text, location) in [
      for (final text in [1.0, 2.0, 3.1])
        for (final location in [true, false]) (text, location),
    ]) {
      testWidgets(
          '$phone, text at ${text}x, location ${location ? 'on' : 'off'}: no '
          'stop is behind the walk card',
          (tester) async {
        tester.view
          ..physicalSize = size
          ..padding = FakeViewPadding(top: statusBar)
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        // Where the last flight to a walk puts the middle of the map.
        ({double lat, double lon, double zoom})? camera;
        var bounds = false;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'camera#animate') {
            final to = (call.arguments as Map)['cameraUpdate'] as List;
            if (to.first == 'newLatLngBounds') bounds = true;
            if (to case ['newCameraPosition', final Map<Object?, Object?> at]) {
              final target = at['target']! as List;
              camera = (
                lat: target[0] as double,
                lon: target[1] as double,
                zoom: at['zoom']! as double,
              );
            }
          }
          return call.method == 'map#getVisibleRegion'
              ? {
                  'sw': [12.96, 77.58],
                  'ne': [12.99, 77.61],
                }
              : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
        final real = MapLibrePlatform.createInstance;
        MapLibrePlatform.createInstance = _Platform.new;
        addTearDown(() => MapLibrePlatform.createInstance = real);

        late DogMapProps props;
        await tester.pumpWidget(ProviderScope(
          overrides: [
            mapLocationProvider.overrideWithValue(_Location(on: location)),
            mapPinRepositoryProvider.overrideWithValue(_Pins([
              for (final (i, name) in ['Laali', 'Biscuit', 'Moti', 'Sheru'].indexed)
                MapPin(
                  dogId: name,
                  cell: encodeGeohash(12.9716 + i * 0.001, 77.5946,
                      precision: 7),
                  kind: DogKind.street,
                  name: name,
                  seenAt: now,
                  expireAt: now.add(MapPin.lifetime),
                ),
            ])),
            dogByIdProvider.overrideWith((ref, id) async => Dog(
                  id: id,
                  name: id,
                  status: 'active',
                  sex: 'unknown',
                  ageBand: 'adult',
                  earNotch: 'unsure',
                  collar: 'unsure',
                  temperamentTags: const [],
                  registeredBy: 'owner',
                )),
          ],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              bottomNavigationBar: const SizedBox(height: _tabs),
              body: MapScreen(
                clock: () => now,
                sheetBodyBuilder: (_, controller) =>
                    ListView(controller: controller),
                mapBuilder: (p) {
                  props = p;
                  return DogMapView(p);
                },
              ),
            ),
          ),
        ));
        await tester.pump();
        await tester.pump();
        // Drawing the paw needs real time.
        final loaded = tester
            .widget<MapLibreMap>(find.byType(MapLibreMap))
            .onStyleLoadedCallback! as Future<void> Function();
        await tester.runAsync(
            () => loaded().timeout(const Duration(seconds: 10)));
        props.onIdle((
          south: 12.96,
          west: 77.58,
          north: 12.99,
          east: 77.61,
          zoom: 15,
        ));
        await tester.pumpAndSettle();
        for (final id in ['Laali', 'Biscuit', 'Moti', 'Sheru']) {
          props.onPinTap(id);
          await tester.pumpAndSettle();
          tester
              .widget<ButtonStyleButton>(find.byKey(const Key('walk-toggle')))
              .onPressed!();
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
        }
        expect(camera, isNull);
        await tester.tap(find.text('Plan the walk'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('walk-summary')), findsOneWidget);

        // The iPhone's map drops the margins of newLatLngBounds, or, given a
        // duration, keeps them until the next move and then jumps
        // (maplibre_gl 0.27.1).
        expect(bounds, isFalse);
        final map = tester.getRect(find.byType(MapLibreMap));
        final card = tester.getRect(find.byKey(const Key('walk-card')));
        Offset onMap(WalkPoint p) {
          final world = 512 * math.pow(2, camera!.zoom);
          double y(double lat) =>
              math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) /
              (2 * math.pi);
          return map.size.center(Offset.zero) +
              Offset((p.lon - camera!.lon) / 360 * world,
                  (y(camera!.lat) - y(p.lat)) * world);
        }

        final walk = props.walk!;
        expect(walk.stops, hasLength(4));
        for (final stop in walk.stops) {
          final at = onMap(stop.at);
          // A pin stands on its place, so it needs its height as well; its
          // name goes under it.
          expect(at.dy - kPinHeight,
              greaterThanOrEqualTo(card.bottom - map.top - 0.5),
              reason: 'card to ${card.bottom}, map from ${map.top}');
          expect(at.dy, lessThanOrEqualTo(map.height - 20));
          expect(at.dx, inInclusiveRange(40, map.width - 40));
        }
        // Enough map to tell the stops apart.
        final ys = [for (final p in walk.path) onMap(p).dy]..sort();
        expect(ys.last - ys.first, greaterThanOrEqualTo(60));
      });
    }
  }

  test('a walk wider than high reaches from side to side; one dog alone is as '
      'near as the map goes', () {
    const size = Size(440, 744), margins = (top: 332.0, bottom: 64.0);
    final wide = walkCamera(size, margins, const [
      (lat: 12.9716, lon: 77.59),
      (lat: 12.9720, lon: 77.60),
    ]);
    // 440 less 48 on either side.
    expect(0.01 / 360 * 512 * math.pow(2, wide.zoom), closeTo(344, 0.01));
    expect(wide.target.longitude, closeTo(77.595, 1e-9));

    final one = walkCamera(size, margins, const [(lat: 12.9716, lon: 77.59)]);
    expect(one.zoom, 18);
    // The middle of the map is north of it: the dog is below the middle.
    expect(one.target.latitude, greaterThan(12.9716));
  });
}
