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

        // [left, top, right, bottom] of the last flight to a whole walk.
        List<double>? margins;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'camera#animate') {
            final to = (call.arguments as Map)['cameraUpdate'] as List;
            if (to.first == 'newLatLngBounds') {
              // Without a duration the iPhone's map takes only the zoom from
              // the margins and centres the walk on the whole map, card and
              // all (maplibre_gl 0.27.1, camera#animate).
              final timed = (call.arguments as Map)['duration'] != null;
              margins = [
                for (final m in to.skip(2)) timed ? (m as num).toDouble() : 0,
              ];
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
        expect(margins, isNull);
        await tester.tap(find.text('Plan the walk'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('walk-summary')), findsOneWidget);

        final [_, top, _, bottom] = margins!;
        final map = tester.getRect(find.byType(MapLibreMap));
        final card = tester.getRect(find.byKey(const Key('walk-card')));
        // A pin stands on its place, so the topmost one needs its height too.
        expect(top, greaterThanOrEqualTo(card.bottom - map.top + kPinHeight),
            reason: 'card to ${card.bottom}, map from ${map.top}');
        // The names under the lowest pins, and enough map to tell the stops
        // apart.
        expect(bottom, greaterThanOrEqualTo(20));
        expect(map.height - top - bottom, greaterThanOrEqualTo(60),
            reason: 'map ${map.height}, margins $top and $bottom');
      });
    }
  }
}
