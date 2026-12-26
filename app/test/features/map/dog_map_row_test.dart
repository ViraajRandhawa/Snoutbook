import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/place_trust.dart' show PlaceSource;
import 'package:pawid/core/widgets/pencil_switch.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart' show HomePlace;
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/pin_cache.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/data/place_search.dart';
import 'package:pawid/features/map/presentation/dog_map_row.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart' show LatLon;

import '../../fakes/place_search.dart';

/// The profile's map row must never place a pin from the phone (complaint 1).
class _NoGps implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.denied;

  @override
  Future<LatLon?> roughPosition() async => null;

  @override
  Future<PinFix> pinCell(DogKind kind) =>
      throw StateError('the map row used the phone’s position');
}

class _Namer implements PlaceNamer {
  const _Namer([
    this.name = const (
      spot: 'Babar Road, Connaught Place',
      district: 'Connaught Place',
      city: 'New Delhi'
    ),
  ]);
  final PlaceName? name;

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async => name;
}

class _Placed {
  _Placed(this.place, this.areaLabel, this.city);
  final HomePlace place;
  final String? areaLabel;
  final String? city;
}

class _FakePins implements MapPinRepository {
  final placed = <_Placed>[];
  final removed = <String>[];
  final worded = <(String, String)>[];
  bool wordsFail = false;

  @override
  Future<void> place(Dog dog, HomePlace place,
      {String? areaLabel, String? city}) async {
    placed.add(_Placed(place, areaLabel, city));
  }

  @override
  Future<void> remove(String dogId) async => removed.add(dogId);

  @override
  Future<void> setWords(String dogId,
      {required String areaLabel, required String city}) async {
    if (wordsFail) throw Exception('offline');
    worded.add((areaLabel, city));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Dog _moti(
        {String? area,
        String? city,
        String? homeSource,
        PlaceSource? placeSource}) =>
    Dog(
      id: 'moti',
      name: 'Moti',
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'me',
      kind: DogKind.street,
      areaLabel: area,
      city: city,
      homeSource: homeSource,
      placeSource: placeSource,
    );

void main() {
  late _FakePins pins;

  Future<void> pump(WidgetTester tester, Dog dog,
      {MapPin? pin, PlaceNamer namer = const _Namer()}) async {
    pins = _FakePins();
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        mapPinRepositoryProvider.overrideWithValue(pins),
        dogPinProvider.overrideWith((ref, id) => Stream.value(pin)),
        placeSearchProvider.overrideWithValue(FakePlaceSearch()),
        mapLocationProvider.overrideWithValue(_NoGps()),
        placeNamerProvider.overrideWithValue(namer),
        pickerMapBuilderProvider
            .overrideWithValue((props) => const SizedBox.expand()),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(body: DogMapRow(dog: dog)),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('switching on asks where the dog lives and puts the pin there, '
      'with its area, in one go', (tester) async {
    await pump(tester, _moti(area: 'Indiranagar', city: 'Bengaluru'),
        namer: const _Namer(null));
    await tester.tap(find.byType(PencilSwitch));
    await tester.pumpAndSettle();
    expect(find.text('Area or street'), findsOneWidget,
        reason: 'the full-screen map sheet');
    expect(find.byKey(const Key('place-choice-0')), findsOneWidget,
        reason: 'the saved area is looked up, and the person says which it is');
    await tester.tap(find.byKey(const Key('place-choice-0')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('place-done')));
    await tester.pumpAndSettle();
    final p = pins.placed.single;
    expect(p.place.cell, hasLength(8));
    expect(p.place.geohash, p.place.cell.substring(0, 5));
    expect(p.place.source, HomeSource.area);
    expect(p.areaLabel, 'Indiranagar');
    expect(p.city, 'Bengaluru');
  });

  testWidgets('nothing is placed until there is a place, or if you back out',
      (tester) async {
    await pump(tester, _moti());
    await tester.tap(find.byType(PencilSwitch));
    await tester.pumpAndSettle();
    final done = tester.widget<CupertinoButton>(
        find.byKey(const Key('place-done')));
    expect(done.onPressed, isNull);

    await tester.tap(find.byKey(const Key('place-cancel')));
    await tester.pumpAndSettle();
    expect(pins.placed, isEmpty);
  });

  testWidgets('“Move the pin” starts at the pin; saved as it was, the place '
      'counts as checked', (tester) async {
    final pin = MapPin(
      dogId: 'moti',
      cell: 'tdr1wxyz',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: DateTime.now(),
    );
    await pump(tester, _moti(), pin: pin);
    expect(find.text('Seen here today'), findsNothing);
    await tester.tap(find.byKey(const Key('map-move-pin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('place-done')));
    await tester.pumpAndSettle();
    expect(pins.placed.single.place.cell, 'tdr1wxyz');
    expect(pins.placed.single.place.source, HomeSource.checked);
  });

  testWidgets('“Move the pin” on an older build’s pin starts at its centre '
      'and saves it as geohash-8', (tester) async {
    final pin = MapPin(
      dogId: 'moti',
      cell: 'tdr1wxy',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: DateTime.now(),
    );
    await pump(tester, _moti(), pin: pin);
    await tester.tap(find.byKey(const Key('map-move-pin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('place-done')));
    await tester.pumpAndSettle();
    final cell = pins.placed.single.place.cell;
    expect(cell, hasLength(8));
    expect(cell, startsWith('tdr1wxy'));
  });

  testWidgets('switching off takes the pin off at once', (tester) async {
    final pin = MapPin(
      dogId: 'moti',
      cell: 'tdr1wxy',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: DateTime.now(),
    );
    await pump(tester, _moti(), pin: pin);
    await tester.tap(find.byType(PencilSwitch));
    await tester.pumpAndSettle();
    expect(pins.removed, ['moti']);
    expect(pins.placed, isEmpty);
    expect(pins.worded, isEmpty, reason: 'there were no words to change');
  });

  group('off the map, the words no longer name the spot (sb50):', () {
    final pin = MapPin(
      dogId: 'moti',
      cell: 'ttnfv2u8',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: DateTime.now(),
    );

    testWidgets('the phone’s words become the neighbourhood', (tester) async {
      await pump(
          tester, _moti(area: 'Babar Road, Connaught Place', city: 'New Delhi'),
          pin: pin);
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(pins.removed, ['moti']);
      expect(pins.worded, [('Connaught Place', 'New Delhi')]);
    });

    testWidgets('the name of a place chosen in the search goes too',
        (tester) async {
      await pump(
          tester,
          _moti(
              area: 'Khan Market',
              city: 'New Delhi',
              placeSource: PlaceSource.typed),
          pin: pin);
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(pins.worded, [('Connaught Place', 'New Delhi')]);
    });

    testWidgets('a person’s own words stay', (tester) async {
      await pump(tester, _moti(area: 'Behind the tea stall', city: 'New Delhi'),
          pin: pin);
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(pins.removed, ['moti']);
      expect(pins.worded, isEmpty);
    });

    testWidgets('when that fails, the owner is told what still shows',
        (tester) async {
      await pump(
          tester, _moti(area: 'Babar Road, Connaught Place', city: 'New Delhi'),
          pin: pin);
      pins.wordsFail = true;
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(pins.removed, ['moti']);
      expect(
          find.text('Moti is off the map, but their page still says “Babar '
              'Road, Connaught Place”. You can change that in Edit details.'),
          findsOneWidget);
    });
  });

  // The Map tab keeps what it loaded for ten minutes, so it has to hear of a
  // change made on this phone.
  group('the Map tab', () {
    final pin = MapPin(
      dogId: 'moti',
      cell: 'tdr1wxyz',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: DateTime.now(),
    );

    PinCache loaded(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(DogMapRow)))
            .read(pinCacheProvider)
          ..put('tdr1w', [pin], DateTime.now());

    testWidgets('loses a pin switched off here (sb49)', (tester) async {
      await pump(tester, _moti(), pin: pin);
      final map = loaded(tester);
      await tester.tap(find.byType(PencilSwitch));
      await tester.pumpAndSettle();
      expect(pins.removed, ['moti']);
      expect(map.pins, isEmpty);
    });

    testWidgets('asks again after a pin is placed here (sb49)',
        (tester) async {
      await pump(tester, _moti(), pin: pin);
      final map = loaded(tester);
      await tester.tap(find.byKey(const Key('map-move-pin')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-done')));
      await tester.pumpAndSettle();
      expect(pins.placed, hasLength(1));
      expect(map.toLoad(['tdr1w'], DateTime.now()), ['tdr1w']);
    });
  });
}
