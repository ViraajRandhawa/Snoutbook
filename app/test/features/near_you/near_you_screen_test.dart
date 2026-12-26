import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
import 'package:pawid/features/map/application/dog_walk.dart' show WalkPoint;
import 'package:pawid/features/map/application/my_position.dart';
import 'package:pawid/features/map/application/walk_picks.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/near_you/presentation/near_you_screen.dart';

class _Pins implements MapPinRepository {
  _Pins(this.pins);

  final List<MapPin> pins;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async => [
        for (final p in pins)
          if (p.cell.startsWith(prefix)) p,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Location implements MapLocation {
  _Location(this.answer);

  MapAccess answer;

  /// What the phone's question gives, when it is asked.
  MapAccess? onAsk;

  /// What a look for the phone gives; none by default.
  Future<WalkPoint?> Function() fix = () async => null;
  var looks = 0;
  var asked = 0;

  @override
  Future<MapAccess> access({required bool ask}) async {
    if (ask) {
      asked++;
      answer = onAsk ?? answer;
    }
    return answer;
  }

  @override
  Future<WalkPoint?> roughPosition() {
    looks++;
    return fix();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final _now = DateTime(2026, 12, 2, 12);
const WalkPoint _here = (lat: 28.6139, lon: 77.2090);

MapPin _pin(String id, String name, double lat, double lon, int daysAgo,
        {DogKind kind = DogKind.street}) =>
    MapPin(
      dogId: id,
      cell: encodeGeohash(lat, lon, precision: 7),
      kind: kind,
      name: name,
      seenAt: _now.subtract(Duration(days: daysAgo)),
    );

Future<void> _pump(WidgetTester tester,
    {WalkPoint? here, List<MapPin> pins = const []}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      myPositionProvider.overrideWith((ref) async => here),
      mapLocationProvider.overrideWithValue(_Location(MapAccess.denied)),
      mapPinRepositoryProvider.overrideWithValue(_Pins(pins)),
      currentUserProvider.overrideWithValue(null),
    ],
    child: MaterialApp(
      theme: buildDarkTheme(),
      home: NearYouScreen(now: () => _now),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('distance and seen labels', () {
    expect(distanceLabel(40), 'about 100 m');
    expect(distanceLabel(640), 'about 600 m');
    expect(distanceLabel(1240), 'about 1.2 km');
    expect(distanceLabel(12400), 'about 12 km');
    expect(seenLabel(_now, _now), 'seen today');
    // Last night is yesterday, however few hours ago (sb47).
    expect(seenLabel(DateTime(2026, 12, 1, 23), DateTime(2026, 12, 2, 8)),
        'seen yesterday');
    expect(seenLabel(DateTime(2026, 11, 30, 23), DateTime(2026, 12, 2, 8)),
        'seen 2 days ago');
    // A phone whose clock is behind.
    expect(seenLabel(DateTime(2026, 12, 4), _now), 'seen today');
    expect(seenLabel(_now.subtract(const Duration(days: 1)), _now),
        'seen yesterday');
    expect(seenLabel(_now.subtract(const Duration(days: 5)), _now),
        'seen 5 days ago');
    expect(seenLabel(_now.subtract(const Duration(days: 21)), _now),
        'seen 3 weeks ago');
    expect(seenLabel(_now.subtract(const Duration(days: 90)), _now),
        'seen 3 months ago');
  });

  testWidgets('the dogs around you, nearest first, with when they were seen',
      (tester) async {
    await _pump(tester, here: _here, pins: [
      _pin('far', 'Bruno', 28.6400, 77.2090, 3),
      _pin('near', 'Kali', 28.6140, 77.2091, 0),
    ]);
    // The large title, and its copy kept for the collapsed bar.
    expect(find.text('Dogs near you'), findsWidgets);
    final kali = tester.getTopLeft(find.text('Kali')).dy;
    final bruno = tester.getTopLeft(find.text('Bruno')).dy;
    expect(kali, lessThan(bruno));
    expect(find.textContaining('seen today'), findsOneWidget);
    expect(find.textContaining('seen 3 days ago'), findsOneWidget);
  });

  testWidgets('by ear, a street dog goes on the walk and off it again (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, here: _here, pins: [
      _pin('kali', 'Kali', 28.6140, 77.2091, 0),
      _pin('kiwi', 'Kiwi', 28.6150, 77.2091, 0, kind: DogKind.pet),
    ]);
    List<String?> actions(String name) => [
          for (final a in find.semantics
                  .byLabel(RegExp('^$name'))
                  .evaluate()
                  .single
                  .getSemanticsData()
                  .customSemanticsActionIds ??
              const <int>[])
            CustomSemanticsAction.getAction(a)?.label,
        ];
    Future<void> act(String name, String label) async {
      tester.semantics.customAction(find.semantics.byLabel(RegExp('^$name')),
          CustomSemanticsAction(label: label));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    expect(actions('Kali'), ['Add to walk']);
    expect(actions('Kiwi'), isEmpty, reason: 'pets are no walk stops');

    await act('Kali', 'Add to walk');
    expect(find.text('Kali is on your walk. Open the map to plan it.'),
        findsOneWidget);
    final app = ProviderScope.containerOf(
        tester.element(find.byType(NearYouScreen)));
    expect(app.read(walkPicksProvider), ['kali']);
    expect(app.read(pinCacheProvider).pins.map((p) => p.dogId), ['kali'],
        reason: 'the map needs to know where the dog is');

    // Its message starts with the name too.
    ScaffoldMessenger.of(tester.element(find.byType(NearYouScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    expect(actions('Kali'), ['Take off your walk']);
    await act('Kali', 'Take off your walk');
    ScaffoldMessenger.of(tester.element(find.byType(NearYouScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    expect(app.read(walkPicksProvider), isEmpty);
    expect(actions('Kali'), ['Add to walk']);
    semantics.dispose();
  });

  group('a list that is behind, and the walk (sb52)', () {
    ProviderContainer app(WidgetTester tester) => ProviderScope.containerOf(
        tester.element(find.byType(NearYouScreen, skipOffstage: false)));

    Future<void> add(WidgetTester tester, String name) async {
      tester.semantics.customAction(find.semantics.byLabel(RegExp('^$name')),
          const CustomSemanticsAction(label: 'Add to walk'));
      await tester.pumpAndSettle();
    }

    MapPin kali({double lat = 28.6140, DogKind kind = DogKind.street}) =>
        _pin('kali', 'Kali', lat, 77.2091, 0, kind: kind);

    for (final (what, change, after) in [
      ('archived', (PinCache c) => c.forget('kali'), <MapPin>[]),
      ('switched off', (PinCache c) => c.changed('kali', off: true), <MapPin>[]),
      ('made a pet', (PinCache c) => c.changed('kali'),
          [kali(kind: DogKind.pet)]),
    ]) {
      testWidgets('$what here since: can\'t go on it', (tester) async {
        final semantics = tester.ensureSemantics();
        final pins = [kali()];
        await _pump(tester, here: _here, pins: pins);
        pins
          ..clear()
          ..addAll(after);
        change(app(tester).read(pinCacheProvider));
        await add(tester, 'Kali');
        expect(find.text('Kali can’t go on your walk any more.'),
            findsOneWidget);
        expect(app(tester).read(walkPicksProvider), isEmpty);
        expect(app(tester).read(pinCacheProvider).pins, isEmpty);
        semantics.dispose();
      });
    }

    testWidgets('moved here since: goes on it with its new place',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final pins = [kali()];
      await _pump(tester, here: _here, pins: pins);
      pins[0] = kali(lat: 28.6400);
      app(tester).read(pinCacheProvider).changed('kali');
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      expect(app(tester).read(pinCacheProvider).pins.single.cell,
          kali(lat: 28.6400).cell);
      semantics.dispose();
    });

    testWidgets('switched off and on again: goes on it, whatever the clock says',
        (tester) async {
      final semantics = tester.ensureSemantics();
      // Seen long before this phone's "now": its clock runs ahead.
      await _pump(tester, here: _here, pins: [kali()]);
      app(tester).read(pinCacheProvider)
        ..changed('kali', off: true)
        ..changed('kali');
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      semantics.dispose();
    });

    testWidgets('gone from the map elsewhere: a new look takes it off the walk',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final pins = [kali(), _pin('moti', 'Moti', 28.6150, 77.2091, 0)];
      await _pump(tester, here: _here, pins: pins);
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      pins.removeAt(0);
      app(tester).invalidate(nearDogsProvider(_here));
      await tester.pumpAndSettle();
      expect(app(tester).read(walkPicksProvider), isEmpty);
      semantics.dispose();
    });

    testWidgets('made a pet elsewhere: a new look takes it off the walk',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final pins = [kali()];
      await _pump(tester, here: _here, pins: pins);
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      pins[0] = kali(kind: DogKind.pet);
      app(tester).invalidate(nearDogsProvider(_here));
      await tester.pumpAndSettle();
      expect(app(tester).read(walkPicksProvider), isEmpty);
      semantics.dispose();
    });

    testWidgets('made a pet or archived here: off the walk, and back with Undo',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final pins = [kali(), _pin('moti', 'Moti', 28.6150, 77.2091, 0)];
      await _pump(tester, here: _here, pins: pins);
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      final cache = app(tester).read(pinCacheProvider);
      ScaffoldMessenger.of(tester.element(find.byType(NearYouScreen)))
          .clearSnackBars();

      pins[0] = kali(kind: DogKind.pet);
      cache.changed('kali');
      await tester.pumpAndSettle();
      expect(app(tester).read(walkPicksProvider), isEmpty);

      final moti = pins.removeLast();
      cache.forget('moti');
      await tester.pumpAndSettle();
      expect(find.text('Moti'), findsNothing);
      pins.add(moti);
      cache.remember('moti');
      await tester.pumpAndSettle();
      expect(find.text('Moti'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('found archived here, restored elsewhere: goes on it',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, here: _here, pins: [kali()]);
      final cache = app(tester).read(pinCacheProvider)..forget('kali');
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);
      expect(cache.forgot('kali'), isFalse,
          reason: 'or the map would drop it again');
      semantics.dispose();
    });

    testWidgets('its page finds it gone: off the walk', (tester) async {
      final semantics = tester.ensureSemantics();
      final pins = [kali()];
      final router = GoRouter(initialLocation: '/near', routes: [
        GoRoute(
            path: '/near',
            builder: (_, _) => NearYouScreen(now: () => _now)),
        GoRoute(
            path: '/dog/:id',
            builder: (_, state) => Consumer(builder: (_, ref, _) {
                  ref.watch(dogByIdProvider(state.pathParameters['id']!));
                  return const Text('the page');
                })),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          myPositionProvider.overrideWith((ref) async => _here),
          mapLocationProvider.overrideWithValue(_Location(MapAccess.denied)),
          mapPinRepositoryProvider.overrideWithValue(_Pins(pins)),
          currentUserProvider.overrideWithValue(null),
          dogByIdProvider.overrideWith((ref, id) {
            ref.keepAlive();
            return null;
          }),
        ],
        child: MaterialApp.router(
            theme: buildDarkTheme(), routerConfig: router),
      ));
      await tester.pumpAndSettle();
      await add(tester, 'Kali');
      expect(app(tester).read(walkPicksProvider), ['kali']);

      await tester.tap(find.text('Kali'));
      await tester.pumpAndSettle();
      expect(find.text('the page'), findsOneWidget);
      pins.clear();
      router.pop();
      await tester.pumpAndSettle();
      expect(app(tester).read(walkPicksProvider), isEmpty);
      expect(find.text('Kali'), findsNothing);
      semantics.dispose();
    });
  });

  testWidgets('nobody around: one line and Register a dog', (tester) async {
    await _pump(tester, here: _here);
    expect(find.text('No dogs on the map around you yet.'), findsOneWidget);
    expect(find.byKey(const Key('near-register')), findsOneWidget);
  });

  testWidgets('location refused for good: the button opens Settings',
      (tester) async {
    final opened = <MapAccess>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        myPositionProvider.overrideWith((ref) async => null),
        mapLocationProvider
            .overrideWithValue(_Location(MapAccess.deniedForever)),
        openLocationSettingsProvider
            .overrideWithValue((access) async => opened.add(access)),
      ],
      child: MaterialApp(theme: buildDarkTheme(), home: const NearYouScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('near-allow-location')));
    await tester.pumpAndSettle();
    expect(opened, [MapAccess.deniedForever]);
  });

  testWidgets('no location: asks for it', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('near-allow-location')), findsOneWidget);
    expect(find.text('Register a dog'), findsOneWidget);
  });

  testWidgets('allowed but not found (indoors): Try again looks again (sb47)',
      (tester) async {
    final location = _Location(MapAccess.granted);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        mapLocationProvider.overrideWithValue(location),
        mapPinRepositoryProvider.overrideWithValue(
            _Pins([_pin('near', 'Kali', 28.6140, 77.2091, 0)])),
      ],
      child: MaterialApp(
          theme: buildDarkTheme(), home: NearYouScreen(now: () => _now)),
    ));
    await tester.pumpAndSettle();
    // It was allowed long ago: asking for it again would be a dead button.
    expect(find.byKey(const Key('near-allow-location')), findsNothing);
    expect(find.textContaining('couldn’t find where you are'), findsOneWidget);

    final fix = Completer<WalkPoint?>();
    location.fix = () => fix.future;
    final before = location.looks;
    await tester.tap(find.byKey(const Key('near-try-again')));
    await tester.pump();
    await tester.pump();
    expect(location.looks, before + 1);
    // The button waits with the person, and takes no second tap.
    expect(
        find.descendant(
            of: find.byKey(const Key('near-try-again')),
            matching: find.byType(CircularProgressIndicator)),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('near-try-again')),
        warnIfMissed: false);
    await tester.pump();
    expect(location.looks, before + 1);

    fix.complete(_here);
    await tester.pumpAndSettle();
    expect(find.text('Kali'), findsOneWidget);
    expect(location.asked, 0);
  });

  Future<_Location> search(WidgetTester tester, MapAccess access) async {
    final location = _Location(access);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        mapLocationProvider.overrideWithValue(location),
        mapPinRepositoryProvider.overrideWithValue(_Pins(const [])),
      ],
      child: MaterialApp(
        theme: buildDarkTheme(),
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => NearYouScreen(now: () => _now)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return location;
  }

  testWidgets('just allowed: nothing is called lost while the phone looks '
      '(sb47)', (tester) async {
    final location = await search(tester, MapAccess.denied);
    final fix = Completer<WalkPoint?>();
    location
      ..onAsk = MapAccess.granted
      ..fix = () => fix.future;
    await tester.tap(find.byKey(const Key('near-allow-location')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(location.looks, 1);
    expect(find.textContaining('couldn’t find where you are'), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const Key('near-allow-location')),
            matching: find.byType(CircularProgressIndicator)),
        findsOneWidget);
    fix.complete(null);
    await tester.pumpAndSettle();
    expect(find.textContaining('couldn’t find where you are'), findsOneWidget);
  });

  testWidgets('leaving while it looks is no failure (sb47)', (tester) async {
    final location = await search(tester, MapAccess.granted);
    final fix = Completer<WalkPoint?>();
    location.fix = () => fix.future;
    await tester.tap(find.byKey(const Key('near-try-again')));
    await tester.pump();
    unawaited(tester
        .state<NavigatorState>(find.byType(Navigator).last)
        .pushReplacement(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('map')))));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('map'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    fix.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
