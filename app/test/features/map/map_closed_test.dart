import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/application/dog_walk.dart';
import 'package:pawid/features/map/presentation/dog_map_view.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart';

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

const _channel = MethodChannel('plugins.flutter.io/maplibre_gl_0');

/// The phone's side of the map. The call named [hold] waits for [release] and
/// then fails with [error]; every other call works.
class _Phone {
  String? hold;
  Exception error = MissingPluginException();
  Completer<void> reached = _completer();
  Completer<void> release = _completer();
  final calls = <String>[];

  Future<Object?> call(MethodCall call) async {
    calls.add(call.method);
    if (call.method == hold) {
      hold = null;
      reached.complete();
      await release.future;
      throw error;
    }
    return call.method == 'map#getVisibleRegion'
        ? {
            'sw': [12.9, 77.5],
            'ne': [13.0, 77.6],
          }
        : null;
  }

  /// The next call to [method] waits, then fails with [with_].
  void failOn(String method, Exception with_) {
    hold = method;
    error = with_;
    reached = _completer();
    release = _completer();
  }

  /// Made outside the test's zone, whose microtasks stand still in runAsync.
  static Completer<void> _completer() => Zone.root.run(Completer<void>.new);
}

final _errors = <String, Exception>{
  'PlatformException': PlatformException(code: 'MAP_NOT_READY'),
  'MissingPluginException': MissingPluginException('closed'),
};

Matcher _is(Exception e) => e is PlatformException
    ? isA<PlatformException>()
    : isA<MissingPluginException>();

void main() {
  late _Phone phone;
  late int ready;
  late int idle;

  setUp(() {
    phone = _Phone();
    ready = 0;
    idle = 0;
    final real = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _Platform.new;
    addTearDown(() => MapLibrePlatform.createInstance = real);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, phone.call);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  });

  final now = DateTime.utc(2026, 11, 16, 12);
  final pins = [
    MapPin(
      dogId: 'a',
      cell: 'tdr1y2b',
      kind: DogKind.pet,
      name: 'a',
      seenAt: now.subtract(const Duration(days: 1)),
    ),
  ];

  Widget app(Widget home) =>
      MaterialApp(theme: buildDarkTheme(), home: Scaffold(body: home));

  Widget map({int recentre = 0, DogWalk? walk}) => app(DogMapView(DogMapProps(
        start: (lat: 12.97, lon: 77.59),
        startZoom: 15,
        pins: pins,
        now: now,
        onIdle: (_) => idle++,
        onPinTap: (_) {},
        onReady: () => ready++,
        recentre: recentre,
        walk: walk,
      )));

  Widget picker({LatLon? centre, PickerGoTo? goTo}) =>
      app(PickerMapView(PickerMapProps(
        start: (lat: 12.97, lon: 77.59),
        startZoom: 15,
        goTo: goTo,
        centre: centre,
        onIdle: (_, _) {},
      )));

  Future<void> open(WidgetTester tester, Widget widget) async {
    await tester.pumpWidget(widget);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox.shrink());

  MapLibreMap view(WidgetTester tester) =>
      tester.widget<MapLibreMap>(find.byType(MapLibreMap));

  /// The future behind a callback the plugin doesn't wait for.
  Future<void> Function() waited(void Function()? callback) =>
      callback! as Future<void> Function();

  /// Drawing the pins and the paw needs real time.
  Future<void> loadStyle(WidgetTester tester) async {
    await tester.runAsync(() => waited(view(tester).onStyleLoadedCallback)()
        .timeout(const Duration(seconds: 10)));
  }

  Future<void> settle(WidgetTester tester) => tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)));

  /// Runs [act] up to the held call, closes the map, then lets the call fail.
  /// An error that gets out fails the test.
  Future<void> closeDuring(
    WidgetTester tester,
    FutureOr<void> Function() act, {
    bool inTest = false,
  }) async {
    if (inTest) {
      await act();
      await settle(tester);
    } else {
      await tester.runAsync(() async {
        unawaited(Future<void>.sync(act));
        await phone.reached.future.timeout(const Duration(seconds: 10));
      });
    }
    expect(phone.reached.isCompleted, isTrue, reason: 'the call was not made');
    await close(tester);
    phone.release.complete();
    await settle(tester);
    await tester.pump();
  }

  for (final MapEntry(key: name, value: error) in _errors.entries) {
    group(name, () {
      // One call of each kind that loading the map makes, first to last.
      for (final call in [
        'style#addImage',
        'style#addSource',
        'fillLayer#add',
        'lineLayer#add',
        'symbolLayer#add',
        'circleLayer#add',
        'source#setGeoJson',
        'map#getVisibleRegion',
      ]) {
        testWidgets('map closed during $call while loading: dropped',
            (tester) async {
          await open(tester, map());
          phone.failOn(call, error);
          await closeDuring(
              tester, waited(view(tester).onStyleLoadedCallback));
          expect(idle, 0);
        });

        testWidgets('map still open when $call fails: goes through',
            (tester) async {
          await open(tester, map());
          phone
            ..failOn(call, error)
            ..release.complete();
          Object? thrown;
          await tester.runAsync(() async {
            try {
              await waited(view(tester).onStyleLoadedCallback)()
                  .timeout(const Duration(seconds: 10));
            } on Object catch (e) {
              thrown = e;
            }
          });
          expect(thrown, _is(error));
        });
      }

      testWidgets('closed while the camera stops: dropped', (tester) async {
        await open(tester, map());
        await loadStyle(tester);
        expect(idle, 1);
        phone.failOn('map#getVisibleRegion', error);
        await closeDuring(tester, waited(view(tester).onCameraIdle));
        expect(idle, 1);
      });

      testWidgets('open while the camera stops: goes through', (tester) async {
        await open(tester, map());
        await loadStyle(tester);
        phone
          ..failOn('map#getVisibleRegion', error)
          ..release.complete();
        Object? thrown;
        await tester.runAsync(() async {
          try {
            await waited(view(tester).onCameraIdle)()
                .timeout(const Duration(seconds: 10));
          } on Object catch (e) {
            thrown = e;
          }
        });
        expect(thrown, _is(error));
      });

      testWidgets('closed during a zoom button\'s move: dropped',
          (tester) async {
        await open(tester, map());
        phone.failOn('camera#animate', error);
        final zoom = tester
            .widget<IconButton>(find.byKey(const Key('map-zoom-in')))
            .onPressed!;
        await closeDuring(tester, zoom);
      });

      testWidgets('open during a zoom button\'s move: goes through',
          (tester) async {
        await open(tester, map());
        phone
          ..failOn('camera#animate', error)
          ..release.complete();
        final zoom = tester
            .widget<IconButton>(find.byKey(const Key('map-zoom-in')))
            .onPressed!;
        final uncaught = <Object>[];
        await tester.runAsync(() async {
          runZonedGuarded(zoom, (e, _) => uncaught.add(e));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        expect(uncaught.single, _is(error));
      });

      testWidgets('closed during "back to the start": dropped', (tester) async {
        await open(tester, map());
        phone.failOn('camera#animate', error);
        await closeDuring(tester, () => tester.pumpWidget(map(recentre: 1)),
            inTest: true);
      });

      testWidgets('closed while the walk is drawn: dropped', (tester) async {
        await open(tester, map());
        await loadStyle(tester);
        phone.failOn('source#setGeoJson', error);
        final walk = DogWalk.plan((lat: 12.97, lon: 77.59), const [
          WalkStop(dogId: 'a', name: 'a', at: (lat: 12.98, lon: 77.6)),
        ]);
        await closeDuring(tester, () => tester.pumpWidget(map(walk: walk)),
            inTest: true);
        expect(phone.calls.last, isNot('camera#animate'));
      });

      for (final call in [
        'source#addGeoJson',
        'fillLayer#add',
        'lineLayer#add',
      ]) {
        testWidgets('picker closed during $call: dropped', (tester) async {
          await open(tester, picker());
          phone.failOn(call, error);
          await closeDuring(
              tester, waited(view(tester).onStyleLoadedCallback));
        });

        testWidgets('picker still open when $call fails: goes through',
            (tester) async {
          await open(tester, picker());
          phone
            ..failOn(call, error)
            ..release.complete();
          Object? thrown;
          await tester.runAsync(() async {
            try {
              await waited(view(tester).onStyleLoadedCallback)()
                  .timeout(const Duration(seconds: 10));
            } on Object catch (e) {
              thrown = e;
            }
          });
          expect(thrown, _is(error));
        });
      }

      testWidgets('picker closed while its circle moves: dropped',
          (tester) async {
        await open(tester, picker());
        await loadStyle(tester);
        phone.failOn('source#setGeoJson', error);
        await closeDuring(
            tester,
            () => tester
                .pumpWidget(picker(centre: (lat: 12.97, lon: 77.59))),
            inTest: true);
      });

      testWidgets('picker closed while it goes to a place: dropped',
          (tester) async {
        await open(tester, picker());
        phone.failOn('camera#animate', error);
        await closeDuring(
            tester,
            () => tester.pumpWidget(picker(
                goTo: (at: (lat: 12.98, lon: 77.6), zoom: 15, seq: 1))),
            inTest: true);
      });
    });
  }

  testWidgets('a closed map gets no more calls', (tester) async {
    await open(tester, map());
    phone.failOn('style#addSource', MissingPluginException('closed'));
    await closeDuring(tester, waited(view(tester).onStyleLoadedCallback));
    expect(phone.calls.last, 'style#addSource');
    expect(ready, 0);
  });

  testWidgets('an open map loads to the end, with none of the plugin\'s own '
      'annotation layers', (tester) async {
    await open(tester, map());
    await loadStyle(tester);
    expect(ready, 1);
    expect(idle, 1);
    phone.calls.clear();
    // The plugin's own style-loaded handler runs before it calls ours.
    await tester.runAsync(() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('map#onStyleLoaded')),
        (_) {},
      );
      for (var i = 0; i < 100 && phone.calls.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await settle(tester);
    expect(phone.calls.first, 'style#addImage', reason: 'ours is the first');
  });
}
