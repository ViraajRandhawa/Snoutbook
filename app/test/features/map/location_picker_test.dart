import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart' show HomeSource;
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/area_geocoder.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart';

const _indiranagar = (lat: 12.9719, lon: 77.6412);

class _FakeGeocoder implements AreaGeocoder {
  _FakeGeocoder(this.places);

  final Map<String, LatLon> places;
  final asked = <String>[];

  @override
  Future<LatLon?> find(String area) async {
    asked.add(area);
    return places[area.split(',').first.trim().toLowerCase()];
  }
}

class _FakeLocation implements MapLocation {
  _FakeLocation({this.access_ = MapAccess.denied, this.fix});

  final MapAccess access_;
  final PinFix? fix;
  final asks = <bool>[];

  @override
  Future<MapAccess> access({required bool ask}) async {
    asks.add(ask);
    return access_;
  }

  @override
  Future<LatLon?> roughPosition() async => (lat: 12.95, lon: 77.6);

  @override
  Future<PinFix> pinCell(DogKind kind) async =>
      fix ?? const PinFix.problem(PinProblem.vague);
}

class _Harness {
  final reports = <PickedLocation>[];
  PickerMapProps? map;
  late void Function(DogKind) setKind;

  PickedLocation get last => reports.last;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  DogKind kind = DogKind.street,
  _FakeGeocoder? geocoder,
  _FakeLocation? location,
  String? initialCell,
  String initialArea = '',
  String initialCity = '',
}) async {
  final h = _Harness();
  var current = kind;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        areaGeocoderProvider.overrideWithValue(
            geocoder ?? _FakeGeocoder({'indiranagar': _indiranagar})),
        mapLocationProvider.overrideWithValue(location ?? _FakeLocation()),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(builder: (context, setState) {
              h.setKind = (k) => setState(() => current = k);
              return LocationPicker(
                kind: current,
                dogName: 'Fofo',
                initialCell: initialCell,
                initialAreaLabel: initialArea,
                initialCity: initialCity,
                onChanged: h.reports.add,
                mapBuilder: (props) {
                  h.map = props;
                  return const SizedBox.expand();
                },
              );
            }),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return h;
}

Future<void> _type(WidgetTester tester, String area,
    {String city = 'Bengaluru'}) async {
  await tester.enterText(find.byKey(const Key('picker-area')), area);
  await tester.enterText(find.byKey(const Key('picker-city')), city);
  await tester.pump(const Duration(seconds: 1)); // the lookup's debounce
  await tester.pump();
}

Future<void> _dropPin(WidgetTester tester) async {
  await tester.tap(find.text('Drop a pin instead'));
  await tester.pump();
}

/// The person moved the map: the camera stopped at [at], [zoom].
Future<void> _moveMap(WidgetTester tester, _Harness h, LatLon at,
    double zoom) async {
  h.map!.onIdle(at, zoom);
  await tester.pump();
}

/// Metres between two points (haversine).
double _metres(LatLon a, LatLon b) {
  const r = 6371008.8;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat);
  final dLon = rad(b.lon - a.lon);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.lat)) *
          math.cos(rad(b.lat)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

LatLon _centreOf(String cell) {
  final c = decodeGeohash(cell);
  return (lat: c.centreLatitude, lon: c.centreLongitude);
}

void main() {
  testWidgets('a found area and city put a street pin at geohash-8, its area '
      'at 5', (tester) async {
    final geocoder = _FakeGeocoder({'indiranagar': _indiranagar});
    final h = await _pump(tester, geocoder: geocoder);
    expect(h.map, isNull, reason: 'no map until there is a place');
    await _type(tester, 'Indiranagar');

    expect(geocoder.asked.last, 'Indiranagar, Bengaluru');
    expect(h.last.status, PickStatus.found);
    expect(h.last.cell, hasLength(8));
    expect(h.last.areaGeohash, h.last.cell!.substring(0, 5));
    expect(h.last.areaLabel, 'Indiranagar');
    expect(h.last.city, 'Bengaluru');
    expect(h.last.source, HomeSource.area);
    expect(h.last.ready, isTrue);
    expect(h.last.placedByHand, isFalse);
    expect(h.map!.centre, isNotNull);
    expect(find.text('Found it. Move the map if the pin is off.'),
        findsOneWidget);
  });

  testWidgets('without a city nothing is looked up', (tester) async {
    final geocoder = _FakeGeocoder({'indiranagar': _indiranagar});
    final h = await _pump(tester, geocoder: geocoder);
    await _type(tester, 'Indiranagar', city: '');
    expect(geocoder.asked, isEmpty);
    expect(h.last.cell, isNull);
    expect(h.last.ready, isFalse);
    expect(find.text('Add the city too.'), findsOneWidget);
  });

  testWidgets('a pet is stored at geohash-8 too, and the owner is told they '
      'can pin a park', (tester) async {
    final h = await _pump(tester, kind: DogKind.pet);
    await _type(tester, 'Indiranagar');
    expect(h.last.cell, hasLength(8));
    expect(find.textContaining('200 m circle'), findsOneWidget);
    expect(find.textContaining('pin a park'), findsOneWidget);
  });

  testWidgets('changing the kind keeps the pin where it is (one precision)',
      (tester) async {
    final h = await _pump(tester);
    await _type(tester, 'Indiranagar');
    final street = h.last.cell!;

    h.setKind(DogKind.pet);
    await tester.pump();
    expect(h.last.cell, street);
  });

  testWidgets('the stored cell is centred on the picked spot, within 21 m',
      (tester) async {
    // 21 m, not 20: a geohash-8 cell is ~36 x 19 m at Indian latitudes, so a
    // spot in a corner is up to ~20.5 m from the centre (~21.2 m at the
    // equator). The map draws the pin and its circle at that centre.
    final h = await _pump(tester);
    await _dropPin(tester);
    for (final spot in <LatLon>[
      _indiranagar,
      (lat: 12.97194, lon: 77.59369),
      (lat: 28.61394, lon: 77.20902),
      (lat: 8.52414, lon: 76.93664),
      (lat: 19.07609, lon: 72.87766),
    ]) {
      await _moveMap(tester, h, spot, 16);
      expect(h.last.cell, hasLength(8));
      expect(_metres(spot, _centreOf(h.last.cell!)), lessThan(21),
          reason: 'picked $spot, stored ${h.last.cell}');
      expect(h.map!.centre, spot, reason: 'the circle is around the pin');
    }
  });

  testWidgets('an area that can’t be found makes the pin required',
      (tester) async {
    final h = await _pump(tester);
    await _type(tester, 'Nowhereabad');

    expect(h.last.status, PickStatus.notFound);
    expect(h.last.pinRequired, isTrue);
    expect(h.last.ready, isFalse);
    expect(h.last.cell, isNull);
    expect(find.textContaining('We couldn’t find that place'), findsOneWidget);

    await _moveMap(tester, h, _indiranagar, 16);
    expect(h.last.status, PickStatus.placed);
    expect(h.last.pinRequired, isFalse);
    expect(h.last.placedByHand, isTrue);
    expect(h.last.source, HomeSource.pin);
    expect(h.last.cell, hasLength(8));
    expect(h.last.areaLabel, 'Nowhereabad');
  });

  testWidgets('“Drop a pin instead” opens the map; no city needed',
      (tester) async {
    final h = await _pump(tester);
    expect(find.text('City'), findsOneWidget);
    await _dropPin(tester);
    expect(h.map, isNotNull);
    expect(find.text('Drop a pin instead'), findsNothing);
    expect(find.text('City (optional)'), findsOneWidget);
    expect(find.byKey(const Key('picker-pin')), findsNothing);

    await _moveMap(tester, h, _indiranagar, 9);
    expect(h.reports.where((r) => r.cell != null), isEmpty);
    expect(find.byKey(const Key('picker-pin')), findsNothing);

    await _moveMap(tester, h, _indiranagar, 15);
    expect(h.last.cell, isNotNull);
    expect(h.last.city, '');
    expect(h.last.ready, isTrue);
    expect(h.last.source, HomeSource.pin);
    expect(find.byKey(const Key('picker-pin')), findsOneWidget);
  });

  testWidgets('the camera arriving at a found place is not a move by hand',
      (tester) async {
    final h = await _pump(tester);
    await _type(tester, 'Indiranagar');
    await _moveMap(tester, h, _indiranagar, 16);
    expect(h.last.status, PickStatus.found);
  });

  testWidgets('a failed lookup keeps a pin put by hand', (tester) async {
    final h = await _pump(tester);
    await _dropPin(tester);
    await _moveMap(tester, h, _indiranagar, 16);
    final placed = h.last.cell;
    await _type(tester, 'Nowhereabad');
    expect(h.last.status, PickStatus.placed);
    expect(h.last.cell, placed);
    expect(find.textContaining('the pin stays where you put it'),
        findsOneWidget);
  });

  testWidgets('“I’m with the dog now” stores exactly the phone’s cell',
      (tester) async {
    final h = await _pump(tester,
        location: _FakeLocation(fix: const PinFix.cell('tdr1wxyz')));
    await tester.tap(find.text('I’m with the dog now'));
    await tester.pump();
    expect(h.last.status, PickStatus.placed);
    expect(h.last.cell, 'tdr1wxyz');
    expect(h.last.source, HomeSource.here);
    expect(h.last.ready, isTrue);
  });

  testWidgets('“I’m with the dog now” says why when there is no fix',
      (tester) async {
    final h = await _pump(tester,
        location: _FakeLocation(
            fix: const PinFix.problem(PinProblem.approximate)));
    await tester.tap(find.text('I’m with the dog now'));
    await tester.pump();
    expect(find.text(pinProblemText(PinProblem.approximate)), findsOneWidget);
    expect(h.reports.where((r) => r.cell != null), isEmpty);
  });

  testWidgets('opening never asks for location or uses it for the pin; '
      'if allowed the map starts nearby, zoomed out', (tester) async {
    final location = _FakeLocation(access_: MapAccess.granted);
    final h = await _pump(tester, location: location);
    await tester.pump();
    expect(location.asks, [false]);
    expect(h.reports.where((r) => r.cell != null), isEmpty);
    await _dropPin(tester);
    expect(h.map!.start, (lat: 12.95, lon: 77.6));
    expect(h.map!.startZoom, lessThan(13));
    expect(h.reports.where((r) => r.cell != null), isEmpty);
  });

  testWidgets('a saved cell starts as the pin (Edit dog)', (tester) async {
    final h = await _pump(tester, initialCell: 'tdr1wxyz');
    final centre = _centreOf('tdr1wxyz');
    expect(h.map!.centre, centre);
    expect(find.byKey(const Key('picker-pin')), findsOneWidget);
    // Moving the map a few metres within the same cell keeps the same cell,
    // and the place still counts as the saved one.
    await _moveMap(tester, h, (lat: centre.lat, lon: centre.lon + 0.00015), 16);
    expect(h.reports.where((r) => r.cell != 'tdr1wxyz'), isEmpty);
  });

  testWidgets('a saved area without a pin is looked up on opening, with the '
      'area alone if there is no city', (tester) async {
    final geocoder = _FakeGeocoder({'indiranagar': _indiranagar});
    final h =
        await _pump(tester, geocoder: geocoder, initialArea: 'Indiranagar');
    await tester.pump();
    expect(geocoder.asked, ['Indiranagar']);
    expect(h.last.status, PickStatus.found);
    expect(h.last.ready, isFalse, reason: 'the city is still wanted');
    expect(find.textContaining('Add the city too'), findsOneWidget);
  });
}
