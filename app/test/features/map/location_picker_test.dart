import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/place_trust.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart' show HomeSource;
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/data/place_search.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/features/map/presentation/map_attribution.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart';
import 'package:pawid/features/map/presentation/place_words_sheet.dart';

import '../../fakes/bad_names.dart';
import '../../fakes/place_search.dart';
import '../../fakes/small_phone.dart';

const _indiranagar = (lat: 12.9719, lon: 77.6412);

class _FakeLocation implements MapLocation {
  _FakeLocation({this.access_ = MapAccess.denied, this.fix});

  final MapAccess access_;
  final PinFix? fix;
  final asks = <bool>[];
  var pins = 0;

  /// A slow fix: held back until this completes.
  Completer<void>? hold;

  @override
  Future<MapAccess> access({required bool ask}) async {
    asks.add(ask);
    return access_;
  }

  @override
  Future<LatLon?> roughPosition() async => (lat: 12.95, lon: 77.6);

  @override
  Future<PinFix> pinCell(DogKind kind) async {
    pins++;
    await hold?.future;
    return fix ?? const PinFix.problem(PinProblem.vague);
  }
}

class _Namer implements PlaceNamer {
  _Namer([this.name = _domlur]);

  static const _domlur =
      (spot: 'Domlur Layout', district: 'Domlur', city: 'Bengaluru');

  PlaceName? name;

  /// A slow answer: held back until this completes.
  Completer<void>? hold;

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async {
    await hold?.future;
    return name;
  }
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
  FakePlaceSearch? search,
  _FakeLocation? location,
  _Namer? namer,
  String? initialCell,
  PlaceSource? initialSource,
  String initialArea = '',
  String initialCity = '',
}) async {
  final h = _Harness();
  var current = kind;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        placeSearchProvider.overrideWithValue(search ?? FakePlaceSearch()),
        mapLocationProvider.overrideWithValue(location ?? _FakeLocation()),
        placeNamerProvider.overrideWithValue(namer ?? _Namer()),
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
                initialSource: initialSource,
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

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('location-row')));
  await tester.pumpAndSettle();
}

Future<void> _done(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('place-done')));
  await tester.pumpAndSettle();
}

/// The person moved the map: the camera stopped at [at], [zoom].
Future<void> _moveMap(
    WidgetTester tester, _Harness h, LatLon at, double zoom) async {
  h.map!.onIdle(at, zoom);
  await tester.pumpAndSettle();
}

Finder _chip(PlaceSource s) => find.byKey(Key('trust-${s.name}'));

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
  testWidgets('largest text on a small phone: the place page works (sb52)',
      (tester) async {
    smallPhoneLargestText(tester);
    final h = await _pump(tester);
    await _open(tester);
    expect(tester.takeException(), isNull);
    final search = tester.getRect(find.byKey(const Key('place-search')));
    for (final words in ['Cancel', 'Done']) {
      final r = tester.getRect(find.text(words));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(320));
      expect(r.bottom, lessThanOrEqualTo(search.top), reason: words);
    }
    // The hint leaves the middle of the map, where the pin goes, in view.
    expect(
        tester.getRect(find.text('Zoom in to where Fofo lives.')).bottom,
        lessThan(284 - 40));
    final mine = tester.getRect(find.text('Use my location'));
    expect(mine.right, lessThanOrEqualTo(320));
    final credit = tester.getRect(find.byType(MapAttribution));
    expect(credit.left, greaterThanOrEqualTo(0));
    expect(credit.top, greaterThanOrEqualTo(mine.bottom - 1));

    // With a place chosen, its chip stands between Cancel and Done.
    await _moveMap(tester, h, _indiranagar, 17);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Done')).right, lessThanOrEqualTo(320));
  });

  testWidgets('the search box keeps its name once something is typed',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    await _open(tester);
    expect(badNames(tester), isEmpty);
    await tester.enterText(find.byKey(const Key('place-search')), 'Indira');
    await tester.pumpAndSettle();
    expect(badNames(tester), isEmpty);
    semantics.dispose();
  });

  group('the row', () {
    testWidgets('empty: asks where the dog lives, no chip, no live map',
        (tester) async {
      final h = await _pump(tester);
      expect(find.text('Where does Fofo live?'), findsOneWidget);
      expect(find.byType(TrustChip), findsNothing);
      expect(find.byType(PlaceSnapshot), findsOneWidget);
      expect(h.map, isNull, reason: 'the map only lives in the sheet');
    });

    testWidgets('a saved place shows its words and its chip (Edit dog)',
        (tester) async {
      await _pump(tester,
          initialCell: 'tdr1y7b2',
          initialSource: PlaceSource.photo,
          initialArea: 'Indiranagar',
          initialCity: 'Bengaluru');
      expect(find.text('Indiranagar, Bengaluru'), findsOneWidget);
      expect(_chip(PlaceSource.photo), findsOneWidget);
      expect(find.text('FROM PHOTO'), findsOneWidget);
    });

    testWidgets('every source has its chip', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Column(children: [
            for (final s in PlaceSource.values) TrustChip(s),
          ]),
        ),
      ));
      for (final words in ['HERE NOW', 'FROM PHOTO', 'PINNED', 'TYPED']) {
        expect(find.text(words), findsOneWidget);
      }
      expect(find.text('CHECK'), findsNWidgets(2), reason: 'upload, conflict');
    });
  });

  group('the map sheet', () {
    testWidgets('opens full screen; Cancel reports nothing', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      expect(find.text('Area or street'), findsOneWidget);
      expect(find.text('Use my location'), findsOneWidget);
      expect(h.map, isNotNull);
      await tester.tap(find.byKey(const Key('place-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Area or street'), findsNothing);
      expect(h.reports, isEmpty);
    });

    testWidgets('a search puts the pin there: TYPED, geohash-8, area at 5',
        (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await searchAndChoose(tester, 'Indiranagar, Bengaluru');
      expect(_chip(PlaceSource.typed), findsOneWidget);
      expect(h.map!.goTo!.at, _indiranagar);
      await _done(tester);
      expect(h.last.cell, encodeGeohash(_indiranagar.lat, _indiranagar.lon,
          precision: 8));
      expect(h.last.areaGeohash, hasLength(kGeohashPrecision));
      expect(h.last.placeSource, PlaceSource.typed);
      expect(h.last.source, HomeSource.area);
      expect(h.last.status, PickStatus.found);
      expect(h.last.areaLabel, 'Indiranagar');
      expect(h.last.city, 'Bengaluru');
      expect(find.text('Indiranagar, Bengaluru'), findsOneWidget,
          reason: 'the row shows what was chosen');
      expect(_chip(PlaceSource.typed), findsOneWidget);
    });

    testWidgets('a search that failed names the connection, and works again '
        '(sb47)', (tester) async {
      final search = FakePlaceSearch()
        ..fail = TimeoutException('no signal');
      await _pump(tester, search: search);
      await _open(tester);
      await searchPlace(tester, 'Indiranagar');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('your connection'), findsOneWidget);
      search.fail = null;
      await searchAndChoose(tester, 'Indiranagar');
      expect(find.byKey(const Key('place-problem')), findsNothing);
      expect(_chip(PlaceSource.typed), findsOneWidget);
    });

    // The spinner never settles, so these pump by hand.
    Future<void> slowSearch(WidgetTester tester) async {
      await tester.enterText(
          find.byKey(const Key('place-search')), 'Indiranagar');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    }

    bool canTapDone(WidgetTester tester) =>
        tester
            .widget<CupertinoButton>(find.byKey(const Key('place-done')))
            .onPressed !=
        null;

    testWidgets('Use my location while a search runs: that is the place, and '
        'Done works (sb49)', (tester) async {
      final search = FakePlaceSearch()
        ..hold = Completer();
      final h = await _pump(tester,
          search: search,
          location: _FakeLocation(fix: const PinFix.cell('tdr1wxyp')));
      await _open(tester);
      await slowSearch(tester);
      await tester.tap(find.byKey(const Key('place-use-my-location')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(canTapDone(tester), isTrue);
      // The search answers after all: too late to move the pin.
      search.hold!.complete();
      await tester.pumpAndSettle();
      expect(canTapDone(tester), isTrue);
      await _done(tester);
      expect(h.last.cell, 'tdr1wxyp');
      expect(h.last.placeSource, PlaceSource.here);
    });

    testWidgets('a pin put by hand while a search runs stays where it was put '
        '(sb49)', (tester) async {
      final search = FakePlaceSearch()
        ..hold = Completer();
      final h = await _pump(tester, search: search);
      await _open(tester);
      await slowSearch(tester);
      const put = (lat: 12.9352, lon: 77.6245);
      h.map!.onIdle(put, 16);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(canTapDone(tester), isTrue);
      search.hold!.complete();
      await tester.pumpAndSettle();
      await _done(tester);
      expect(_metres(_centreOf(h.last.cell!), put), lessThan(40));
      expect(h.last.placeSource, PlaceSource.pinned);
    });

    testWidgets('a place that can’t be found says so; Done stays off',
        (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await searchPlace(tester, 'Nowhere Nagar');
      expect(
          find.text('Couldn’t find “Nowhere Nagar”. Try the name of the area '
              'or of something close by.'),
          findsOneWidget);
      await _done(tester);
      expect(find.text('Area or street'), findsOneWidget, reason: 'still open');
      expect(h.reports, isEmpty);
    });

    group('the list of places (sb50):', () {
      const market = FoundPlace(
        name: 'Khan Market',
        address: 'Rabindra Nagar, New Delhi',
        at: (lat: 28.6003, lon: 77.2268),
        city: 'New Delhi',
        metres: 2900,
      );
      const bhopal = FoundPlace(
        name: 'Khan Market',
        address: 'Bhopal, Madhya Pradesh',
        at: (lat: 23.25, lon: 77.41),
        city: 'Bhopal',
        metres: 594600,
      );

      testWidgets('the pin stays until one is chosen, and then has its name',
          (tester) async {
        final h = await _pump(tester,
            search: FakePlaceSearch([market, bhopal]),
            namer: _Namer(null),
            initialCell: 'tdr1y7b2',
            initialArea: 'Koramangala',
            initialCity: 'Bengaluru');
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        expect(h.map!.goTo, isNull, reason: 'nobody chose yet');
        expect(h.map!.centre, _centreOf('tdr1y7b2'));
        expect(find.byKey(const Key('place-words')), findsNothing);
        expect(find.text('Rabindra Nagar, New Delhi · 2.9\u00A0km'), findsOneWidget);
        expect(find.text('Bhopal, Madhya Pradesh · 595\u00A0km'), findsOneWidget);
        await tester.tap(find.byKey(const Key('place-choice-1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('place-choices')), findsNothing);
        expect(h.map!.goTo!.at, bhopal.at);
        await _done(tester);
        expect(h.last.areaLabel, 'Khan Market');
        expect(h.last.city, 'Bhopal');
        expect(h.last.placeSource, PlaceSource.typed);
      });

      testWidgets('closed without choosing, nothing has changed',
          (tester) async {
        final h = await _pump(tester,
            search: FakePlaceSearch([market]),
            initialCell: 'tdr1y7b2',
            initialArea: 'Koramangala',
            initialCity: 'Bengaluru');
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        await _done(tester);
        expect(h.last.cell, 'tdr1y7b2');
        expect(h.last.areaLabel, 'Koramangala');
      });

      testWidgets('a pet gets the neighbourhood there, never the place itself',
          (tester) async {
        for (final (named, area, city) in [
          (
            (
              spot: 'Khan Market',
              district: 'Rabindra Nagar',
              city: 'New Delhi'
            ),
            'Rabindra Nagar',
            'New Delhi'
          ),
          // The phone has no name for it: the town.
          (null, 'New Delhi', ''),
        ]) {
          final h = await _pump(tester,
              kind: DogKind.pet,
              namer: _Namer(named),
              search: FakePlaceSearch([market]));
          await _open(tester);
          await searchAndChoose(tester, 'Khan Market');
          await _done(tester);
          expect(h.last.areaLabel, area);
          expect(h.last.city, city);
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('other words while it still searches: the old answer never '
          'shows', (tester) async {
        final search = FakePlaceSearch([market])..hold = Completer();
        await _pump(tester, search: search);
        await _open(tester);
        await tester.enterText(
            find.byKey(const Key('place-search')), 'Khan Market');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.enterText(
            find.byKey(const Key('place-search')), 'Lodhi Garden');
        search.hold!.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('place-choices')), findsNothing);
      });

      testWidgets('a place chosen while the phone looks for its own position '
          'stays', (tester) async {
        final location = _FakeLocation(fix: const PinFix.cell('tdr1wxyp'))
          ..hold = Completer();
        final h = await _pump(tester,
            search: FakePlaceSearch([market]), location: location);
        await _open(tester);
        await tester.enterText(
            find.byKey(const Key('place-search')), 'Khan Market');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.tap(find.byKey(const Key('place-use-my-location')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('place-choice-0')));
        await tester.pump();
        location.hold!.complete();
        await tester.pumpAndSettle();
        await _done(tester);
        expect(h.last.placeSource, PlaceSource.typed);
        expect(h.last.areaLabel, 'Khan Market');
      });

      testWidgets('nothing near: says so before the far ones', (tester) async {
        await _pump(tester,
            search: FakePlaceSearch([bhopal])..nothingNear = true);
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        expect(
            find.text('Nothing called “Khan Market” near here. Further away:'),
            findsOneWidget);
      });

      testWidgets('looks around the pin, or where the map is; not around the '
          'middle of India', (tester) async {
        final search = FakePlaceSearch([market]);
        final h = await _pump(tester, search: search);
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        expect(search.around.last, isNull);
        const delhi = (lat: 28.6, lon: 77.2);
        await _moveMap(tester, h, delhi, 11);
        await searchPlace(tester, 'Khan Market');
        expect(search.around.last, delhi);
        await _moveMap(tester, h, _indiranagar, 16);
        await searchPlace(tester, 'Khan Market');
        expect(search.around.last, _indiranagar);
        // Moved on to another city, the pin left behind.
        await _moveMap(tester, h, delhi, 11);
        await searchPlace(tester, 'Khan Market');
        expect(search.around.last, delhi);
        await _moveMap(tester, h, (lat: 22.5, lon: 79.0), 4);
        await searchPlace(tester, 'Khan Market');
        expect(search.around.last, _indiranagar);
      });

      testWidgets('other words, or a pin put by hand, take the list away',
          (tester) async {
        final h = await _pump(tester, search: FakePlaceSearch([market]));
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        await tester.enterText(find.byKey(const Key('place-search')), 'Khan');
        await tester.pump();
        expect(find.byKey(const Key('place-choices')), findsNothing);
        await searchPlace(tester, 'Khan Market');
        await _moveMap(tester, h, _indiranagar, 16);
        expect(find.byKey(const Key('place-choices')), findsNothing);
      });

      testWidgets('largest text on a small phone: every place can be reached',
          (tester) async {
        final semantics = tester.ensureSemantics();
        smallPhoneLargestText(tester);
        final h =
            await _pump(tester, search: FakePlaceSearch([market, bhopal]));
        await _open(tester);
        await searchPlace(tester, 'Khan Market');
        expect(tester.takeException(), isNull);
        expect(badNames(tester), isEmpty);
        await tester.scrollUntilVisible(
            find.byKey(const Key('place-choice-1')), 60,
            scrollable: find
                .descendant(
                    of: find.byKey(const Key('place-choices')),
                    matching: find.byType(Scrollable))
                .first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('place-choice-1')));
        await tester.pumpAndSettle();
        expect(h.map!.goTo!.at, bhopal.at);
        semantics.dispose();
      });
    });

    testWidgets('the camera arriving at a found place is not a move by hand',
        (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await searchAndChoose(tester, 'Indiranagar, Bengaluru');
      await _moveMap(tester, h, _indiranagar, 16);
      expect(_chip(PlaceSource.typed), findsOneWidget);
    });

    testWidgets('moving the map by hand: PINNED, named on the phone',
        (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await searchAndChoose(tester, 'Indiranagar, Bengaluru');
      await _moveMap(tester, h, (lat: 12.9605, lon: 77.6380), 16);
      expect(_chip(PlaceSource.pinned), findsOneWidget);
      await _done(tester);
      expect(h.last.placeSource, PlaceSource.pinned);
      expect(h.last.source, HomeSource.pin);
      expect(h.last.placedByHand, isTrue);
      expect(h.last.areaLabel, 'Domlur Layout');
    });

    testWidgets('a pet moved by hand gets the district, not the spot (sb50)',
        (tester) async {
      final h = await _pump(tester, kind: DogKind.pet);
      await _open(tester);
      await _moveMap(tester, h, (lat: 12.9605, lon: 77.6380), 16);
      expect(find.text('Domlur, Bengaluru'), findsOneWidget);
      await _done(tester);
      expect(h.last.areaLabel, 'Domlur');
    });

    testWidgets('zoomed out, a move puts no pin', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await _moveMap(tester, h, _indiranagar, 10);
      expect(find.byType(TrustChip), findsNothing);
      await _done(tester);
      expect(h.reports, isEmpty);
    });

    testWidgets('the stored cell is centred on the picked spot, within 21 m',
        (tester) async {
      // 21 m, not 20: a geohash-8 cell is ~36 x 19 m at Indian latitudes, so
      // a spot in a corner is up to ~20.5 m from the centre.
      for (final spot in <LatLon>[
        _indiranagar,
        (lat: 12.97194, lon: 77.59369),
        (lat: 28.61394, lon: 77.20902),
        (lat: 8.52414, lon: 76.93664),
        (lat: 19.07609, lon: 72.87766),
      ]) {
        final h = await _pump(tester);
        await _open(tester);
        await _moveMap(tester, h, spot, 16);
        expect(h.map!.centre, spot, reason: 'the circle is around the pin');
        await _done(tester);
        expect(h.last.cell, hasLength(8));
        expect(_metres(spot, _centreOf(h.last.cell!)), lessThan(21),
            reason: 'picked $spot, stored ${h.last.cell}');
      }
    });

    testWidgets('Use my location: a street dog within 100 m is HERE NOW',
        (tester) async {
      const cell = 'tdr1y7b2';
      final h = await _pump(tester,
          location: _FakeLocation(fix: const PinFix.cell(cell)));
      await _open(tester);
      await tester.tap(find.byKey(const Key('place-use-my-location')));
      await tester.pumpAndSettle();
      expect(_chip(PlaceSource.here), findsOneWidget);
      await _done(tester);
      expect(h.last.cell, cell);
      expect(h.last.placeSource, PlaceSource.here);
      expect(h.last.source, HomeSource.here);
    });

    testWidgets('Use my location for a pet is PINNED (the fix may be rough)',
        (tester) async {
      final h = await _pump(tester,
          kind: DogKind.pet,
          location: _FakeLocation(fix: const PinFix.cell('tdr1y7b2')));
      await _open(tester);
      await tester.tap(find.byKey(const Key('place-use-my-location')));
      await tester.pumpAndSettle();
      await _done(tester);
      expect(h.last.placeSource, PlaceSource.pinned);
    });

    testWidgets('Use my location says why when there is no fix',
        (tester) async {
      final h = await _pump(tester,
          location: _FakeLocation(
              fix: const PinFix.problem(PinProblem.vague)));
      await _open(tester);
      await tester.tap(find.byKey(const Key('place-use-my-location')));
      await tester.pumpAndSettle();
      expect(find.text(pinProblemText(PinProblem.vague)), findsOneWidget);
      expect(h.reports, isEmpty);
    });

    testWidgets('opening never asks for location or uses it for the pin',
        (tester) async {
      final location = _FakeLocation(access_: MapAccess.granted);
      final h = await _pump(tester, location: location);
      await _open(tester);
      expect(location.asks, [false]);
      expect(location.pins, 0);
      expect(h.map!.goTo!.at, (lat: 12.95, lon: 77.6),
          reason: 'only where the map starts looking');
      expect(find.byType(TrustChip), findsNothing);
    });

    testWidgets('a saved place: Done without moving keeps it and its source',
        (tester) async {
      const cell = 'tdr1y7b2';
      final h = await _pump(tester,
          initialCell: cell,
          initialSource: PlaceSource.photo,
          initialArea: 'Indiranagar',
          initialCity: 'Bengaluru');
      await _open(tester);
      expect(h.map!.centre, _centreOf(cell));
      await _done(tester);
      expect(h.last.cell, cell);
      expect(h.last.placeSource, PlaceSource.photo);
      expect(h.last.areaLabel, 'Indiranagar');
    });
  });

  group('the words of a place (sb50)', () {
    const far = (lat: 12.9605, lon: 77.6380);
    const cell = 'tdr1y7b2';

    Future<_Harness> saved(WidgetTester tester,
            {_Namer? namer,
            DogKind kind = DogKind.street,
            String area = 'Connaught Place'}) =>
        _pump(tester,
            namer: namer,
            kind: kind,
            initialCell: cell,
            initialSource: PlaceSource.photo,
            initialArea: area,
            initialCity: 'New Delhi');

    Future<void> write(WidgetTester tester, String area) async {
      await tester.tap(find.byKey(const Key('place-words')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('place-words-area')), area);
      await tester.pump();
      await tester.tap(find.byKey(const Key('place-words-save')));
      await tester.pumpAndSettle();
    }

    testWidgets('can be corrected, and the pin stays where it is',
        (tester) async {
      final h = await saved(tester);
      await _open(tester);
      expect(find.text('Connaught Place, New Delhi'), findsOneWidget);
      await write(tester, 'Mandi House');
      expect(find.text('Mandi House, New Delhi'), findsOneWidget);
      await _done(tester);
      expect(h.last.areaLabel, 'Mandi House');
      expect(h.last.city, 'New Delhi');
      expect(h.last.cell, cell);
      expect(h.last.placeSource, PlaceSource.photo);
    });

    testWidgets('a word nobody should read is refused, a real place is not',
        (tester) async {
      await saved(tester);
      await _open(tester);
      await write(tester, 'Chutiya Nagar');
      expect(find.text(kPlaceWordsRefused), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('place-words-area')), 'Bhangi Colony');
      await tester.pump();
      expect(find.text(kPlaceWordsRefused), findsNothing);
      await tester.tap(find.byKey(const Key('place-words-save')));
      await tester.pumpAndSettle();
      expect(find.text('Bhangi Colony, New Delhi'), findsOneWidget);
    });

    testWidgets('a nudge of the pin keeps what the person wrote, a new place '
        'does not', (tester) async {
      final h = await saved(tester);
      await _open(tester);
      await write(tester, 'Mandi House');
      final at = _centreOf(cell);
      await _moveMap(tester, h, (lat: at.lat + 0.001, lon: at.lon), 16);
      expect(find.text('Mandi House, New Delhi'), findsOneWidget);
      await _moveMap(tester, h, far, 16);
      expect(find.text('Domlur Layout, Bengaluru'), findsOneWidget);
    });

    testWidgets('a pin moved away with no signal keeps no old words',
        (tester) async {
      final h = await saved(tester, namer: _Namer(null));
      await _open(tester);
      await _moveMap(tester, h, far, 16);
      expect(find.text('Give this place a name'), findsOneWidget);
      await _done(tester);
      expect(h.last.areaLabel, '');
      expect(h.last.city, '');
      expect(find.text('Pinned on the map'), findsOneWidget);
    });

    testWidgets('Done waits for the name that is on its way', (tester) async {
      final namer = _Namer()..hold = Completer();
      final h = await saved(tester, namer: namer);
      await _open(tester);
      h.map!.onIdle(far, 16);
      await tester.pump();
      expect(find.text('Finding the name…'), findsOneWidget);
      await tester.tap(find.byKey(const Key('place-done')));
      await tester.pump(const Duration(seconds: 1));
      expect(h.reports, isEmpty);
      namer.hold!.complete();
      await tester.pumpAndSettle();
      expect(h.last.areaLabel, 'Domlur Layout');
    });

    testWidgets('Done does not wait for ever', (tester) async {
      final namer = _Namer()..hold = Completer();
      final h = await saved(tester, namer: namer);
      await _open(tester);
      h.map!.onIdle(far, 16);
      await tester.pump();
      await tester.tap(find.byKey(const Key('place-done')));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(h.last.areaLabel, '');
      namer.hold!.complete();
      await tester.pump();
    });

    testWidgets('a name still on its way does not replace a searched place',
        (tester) async {
      final namer = _Namer()..hold = Completer();
      final h = await saved(tester, namer: namer);
      await _open(tester);
      h.map!.onIdle(far, 16);
      await tester.pump();
      await searchAndChoose(tester, 'Indiranagar, Bengaluru');
      namer.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Indiranagar, Bengaluru'), findsWidgets);
      await _done(tester);
      expect(h.last.areaLabel, 'Indiranagar');
    });

    testWidgets('opened again: Done without a change keeps where the words '
        'come from', (tester) async {
      final h = await _pump(tester);
      await _open(tester);
      await _moveMap(tester, h, far, 16);
      await _done(tester);
      final first = h.last;
      expect(first.found, isNotNull);
      await _open(tester);
      await _done(tester);
      expect(h.reports, hasLength(2));
      expect(h.last.found, first.found);
      expect(h.last.wordsByHand, isFalse);
    });

    testWidgets('opened again: a nudge still keeps what the person wrote',
        (tester) async {
      final h = await saved(tester);
      await _open(tester);
      await write(tester, 'Behind the tea stall');
      await _done(tester);
      expect(h.last.wordsByHand, isTrue);
      expect(h.last.found, isNull);
      await _open(tester);
      final at = _centreOf(cell);
      await _moveMap(tester, h, (lat: at.lat + 0.001, lon: at.lon), 16);
      await _done(tester);
      expect(h.last.areaLabel, 'Behind the tea stall');
      expect(h.last.wordsByHand, isTrue);
    });

    testWidgets('while Done waits, nothing else can be tapped or moved',
        (tester) async {
      final namer = _Namer()..hold = Completer();
      final h = await saved(tester, namer: namer);
      await _open(tester);
      h.map!.onIdle(far, 16);
      await tester.pump();
      await tester.tap(find.byKey(const Key('place-done')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('place-words')),
          warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('place-words-save')), findsNothing);
      h.map!.onIdle((lat: 28.6257, lon: 77.2342), 16);
      await tester.pump();
      namer.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('place-done')), findsNothing);
      expect(h.last.areaLabel, 'Domlur Layout');
      expect(h.last.cell, encodeGeohash(far.lat, far.lon, precision: 8));
    });

    testWidgets('largest text on a small phone: the words and the sheet work',
        (tester) async {
      final semantics = tester.ensureSemantics();
      smallPhoneLargestText(tester);
      await saved(tester);
      await _open(tester);
      expect(badNames(tester), isEmpty);
      await tester.tap(find.byKey(const Key('place-words')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectWhole(tester, kPlaceWordsTitle);
      expect(badNames(tester), isEmpty);
      // The keyboard comes up by itself, and the field is above it.
      tester.view.viewInsets =
          FakeViewPadding(bottom: 260 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final screen =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
          tester.getRect(find.byKey(const Key('place-words-area'))).bottom,
          lessThanOrEqualTo(screen - 260));
      await tester.ensureVisible(find.byKey(const Key('place-words-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-words-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('place-words-save')), findsNothing);
      semantics.dispose();
    });
  });

  testWidgets('changing the kind reports the place again (one precision)',
      (tester) async {
    final h = await _pump(tester);
    await _open(tester);
    await searchAndChoose(tester, 'Indiranagar, Bengaluru');
    await _done(tester);
    final before = h.last.cell;
    h.setKind(DogKind.pet);
    await tester.pumpAndSettle();
    expect(h.reports, hasLength(2));
    expect(h.last.cell, before);
  });

  group('the conflict question', () {
    testWidgets('asks once, inline; each button answers', (tester) async {
      final answers = <bool>[];
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: PlaceQuestion(
            photoPlace: 'Havelock Island',
            otherPlace: 'Delhi',
            dogName: 'Tim',
            onAnswer: answers.add,
          ),
        ),
      ));
      expect(
          find.text('Photo taken in Havelock Island. Does Tim live there?',
              findRichText: true),
          findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.byKey(const Key('place-answer-photo')));
      await tester.tap(find.byKey(const Key('place-answer-other')));
      expect(answers, [true, false]);
    });
  });

  test('placeText', () {
    expect(placeText('Indiranagar', 'Bengaluru'), 'Indiranagar, Bengaluru');
    expect(placeText(' ', ''), 'Pinned on the map');
    expect(placeText(null, 'Delhi'), 'Delhi');
  });
}
