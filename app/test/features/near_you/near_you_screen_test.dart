import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/map/application/dog_walk.dart' show WalkPoint;
import 'package:pawid/features/map/application/my_position.dart';
import 'package:pawid/features/map/data/map_location.dart';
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

class _Refused implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async =>
      MapAccess.deniedForever;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final _now = DateTime(2026, 12, 2, 12);
const WalkPoint _here = (lat: 28.6139, lon: 77.2090);

MapPin _pin(String id, String name, double lat, double lon, int daysAgo) =>
    MapPin(
      dogId: id,
      cell: encodeGeohash(lat, lon, precision: 7),
      kind: DogKind.street,
      name: name,
      seenAt: _now.subtract(Duration(days: daysAgo)),
    );

Future<void> _pump(WidgetTester tester,
    {WalkPoint? here, List<MapPin> pins = const []}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      myPositionProvider.overrideWith((ref) async => here),
      mapPinRepositoryProvider.overrideWithValue(_Pins(pins)),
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
        mapLocationProvider.overrideWithValue(_Refused()),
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
}
