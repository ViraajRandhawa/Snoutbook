import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart'
    show showEditDogSheet;
import 'package:pawid/features/map/data/area_geocoder.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart' show LatLon;

// Edit dog: the place picked there is the one the row shows and Save stores,
// whatever happens in between (sb49).

const _moti = Dog(
  id: 'moti',
  name: 'Moti',
  status: 'active',
  sex: 'unknown',
  ageBand: 'adult',
  earNotch: 'unsure',
  collar: 'unsure',
  temperamentTags: [],
  registeredBy: 'me',
  kind: DogKind.street,
  areaLabel: 'Koramangala',
  city: 'Bengaluru',
);

class _Dogs implements DogRepository {
  final saved = <(DogDetails, HomePlace?)>[];
  bool offline = false;

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => Stream.value(const []);

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
          {HomePlace? place}) async {
    if (offline) throw Exception('offline');
    saved.add((details, place));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// The dog's pin, live: [error] is a read that failed. The watch started
/// after that has no answer yet.
class _Pins implements MapPinRepository {
  final _pin = MapPin(
    dogId: 'moti',
    cell: 'tdr1vxyz',
    kind: DogKind.street,
    name: 'Moti',
    seenAt: DateTime.now(),
  );
  StreamController<MapPin?>? _first;

  void error() => _first!.addError(Exception('offline'));

  @override
  Stream<MapPin?> watchPin(String dogId) {
    if (_first != null) return StreamController<MapPin?>().stream;
    return (_first = StreamController<MapPin?>()..add(_pin)).stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Geocoder implements AreaGeocoder {
  @override
  Future<LatLon?> find(String area) async => (lat: 12.9719, lon: 77.6412);
}

class _Namer implements PlaceNamer {
  PlaceName? name = (
    spot: 'Jyoti Nivas College',
    district: 'Koramangala',
    city: 'Bengaluru',
  );
  Completer<void>? hold;

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async {
    await hold?.future;
    return name;
  }
}

class _NoGps implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.denied;

  @override
  Future<LatLon?> roughPosition() async => null;

  @override
  Future<PinFix> pinCell(DogKind kind) => throw StateError('not asked for');
}

void main() {
  late _Dogs dogs;
  late _Pins pins;
  late _Namer namer;

  Future<void> openEdit(WidgetTester tester, {Dog dog = _moti}) async {
    dogs = _Dogs();
    pins = _Pins();
    namer = _Namer();
    // Tall: every field of the sheet is built.
    tester.view.physicalSize = const Size(800, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Asha'))),
        dogRepositoryProvider.overrideWithValue(dogs),
        mapPinRepositoryProvider.overrideWithValue(pins),
        areaGeocoderProvider.overrideWithValue(_Geocoder()),
        mapLocationProvider.overrideWithValue(_NoGps()),
        placeNamerProvider.overrideWithValue(namer),
        pickerMapBuilderProvider
            .overrideWithValue((props) => const SizedBox.expand()),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showEditDogSheet(context, ref, dog),
              child: const Text('edit'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('edit'));
    await tester.pumpAndSettle();
  }

  Finder row(String words) => find.descendant(
      of: find.byKey(const Key('location-row')), matching: find.text(words));

  Future<void> search(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('location-row')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('place-search')), 'Indiranagar, Bengaluru');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('place-done')));
    await tester.pumpAndSettle();
  }

  Future<(DogDetails, HomePlace?)> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    return dogs.saved.single;
  }

  testWidgets('the row keeps the place just picked when street dog becomes pet',
      (tester) async {
    await openEdit(tester);
    expect(row('Koramangala, Bengaluru'), findsOneWidget);
    await search(tester);
    await done(tester);
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);

    await tester.tap(find.text('Pet'));
    await tester.pumpAndSettle();
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);
    final (details, place) = await save(tester);
    expect(details.kind, DogKind.pet);
    expect(details.areaLabel, 'Indiranagar');
    expect(place?.source, HomeSource.area);
  });

  testWidgets('the row keeps the place just picked when Save fails',
      (tester) async {
    await openEdit(tester);
    await search(tester);
    await done(tester);
    dogs.offline = true;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-error')), findsOneWidget);
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);
  });

  testWidgets('the row keeps the place just picked when it was scrolled away',
      (tester) async {
    await openEdit(tester);
    await search(tester);
    await done(tester);

    // A phone's height: the row is far below the top of the sheet.
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('location-row'), skipOffstage: false),
        findsNothing);
    final list = tester
        .widget<ListView>(find
            .ancestor(of: find.text('Edit Moti'), matching: find.byType(ListView))
            .first)
        .controller!;
    for (var i = 0; i < 3; i++) {
      list.jumpTo(list.position.maxScrollExtent); // an estimate at first
      await tester.pumpAndSettle();
    }
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);
  });

  testWidgets('a pin that can’t be read again leaves the place just picked',
      (tester) async {
    await openEdit(tester);
    await search(tester);
    await done(tester);
    pins.error();
    await tester.pumpAndSettle();
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);
  });

  testWidgets('a pin that can’t be read again while the map is open: Done still '
      'counts', (tester) async {
    await openEdit(tester);
    await search(tester);
    pins.error();
    await tester.pumpAndSettle();
    await done(tester);
    expect(row('Indiranagar, Bengaluru'), findsOneWidget);
    final (details, place) = await save(tester);
    expect(details.areaLabel, 'Indiranagar');
    expect(place, isNotNull);
  });

  // A street dog on the map is named by its spot. As a pet, or once it is off
  // the map, everybody may read only the neighbourhood.
  group('another kind changes the words of the place (sb50):', () {
    const spot = Dog(
      id: 'moti',
      name: 'Moti',
      status: 'active',
      sex: 'unknown',
      ageBand: 'adult',
      earNotch: 'unsure',
      collar: 'unsure',
      temperamentTags: [],
      registeredBy: 'me',
      kind: DogKind.street,
      areaLabel: 'Jyoti Nivas College',
      city: 'Bengaluru',
    );

    Future<void> kind(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('street dog to pet, with the place’s row out of sight',
        (tester) async {
      await openEdit(tester, dog: spot);
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpAndSettle();
      // At the bottom edge: the place's row further down is not even built.
      await Scrollable.ensureVisible(tester.element(find.text('Pet')),
          alignment: 1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('location-row'), skipOffstage: false),
          findsNothing);
      await kind(tester, 'Pet');
      expect(find.text('The place now reads “Koramangala, Bengaluru”.'),
          findsOneWidget);
      final (details, place) = await save(tester);
      expect(details.kind, DogKind.pet);
      expect(details.areaLabel, 'Koramangala');
      expect(details.city, 'Bengaluru');
      expect(place, isNull, reason: 'the place itself was not set anew');
    });

    testWidgets('and back again: the old words are there', (tester) async {
      await openEdit(tester, dog: spot);
      await kind(tester, 'Pet');
      expect(row('Koramangala, Bengaluru'), findsOneWidget);
      await kind(tester, 'Street dog');
      expect(row('Jyoti Nivas College, Bengaluru'), findsOneWidget);
      expect(find.byKey(const Key('kind-place-words')), findsNothing);
    });

    testWidgets('Save waits for the new words', (tester) async {
      await openEdit(tester, dog: spot);
      namer.hold = Completer();
      await tester.tap(find.text('Pet'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Finding the neighbourhood’s name…'), findsOneWidget);
      await tester.tap(find.text('Save'), warnIfMissed: false);
      await tester.pump();
      expect(dogs.saved, isEmpty);
      namer.hold!.complete();
      await tester.pumpAndSettle();
      final (details, _) = await save(tester);
      expect(details.areaLabel, 'Koramangala');
    });

    testWidgets('no answer: the spot goes all the same', (tester) async {
      await openEdit(tester, dog: spot);
      namer.name = null;
      await kind(tester, 'Pet');
      final (details, _) = await save(tester);
      expect(details.areaLabel, 'Bengaluru');
      expect(details.city, isNull);
    });

    testWidgets('a person’s own words stay', (tester) async {
      await openEdit(tester);
      await kind(tester, 'Pet');
      expect(find.byKey(const Key('kind-place-words')), findsNothing);
      final (details, _) = await save(tester);
      expect(details.areaLabel, 'Koramangala');
    });

    testWidgets('a pet that becomes a street dog leaves the map, so it keeps '
        'the neighbourhood', (tester) async {
      await openEdit(tester,
          dog: const Dog(
            id: 'moti',
            name: 'Moti',
            status: 'active',
            sex: 'unknown',
            ageBand: 'adult',
            earNotch: 'unsure',
            collar: 'unsure',
            temperamentTags: [],
            registeredBy: 'me',
            kind: DogKind.pet,
            areaLabel: 'Koramangala',
            city: 'Bengaluru',
          ));
      await kind(tester, 'Street dog');
      final (details, _) = await save(tester);
      expect(details.kind, DogKind.street);
      expect(details.areaLabel, 'Koramangala');
    });
  });
}
