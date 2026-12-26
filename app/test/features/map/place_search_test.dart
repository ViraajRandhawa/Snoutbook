import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/data/place_search.dart';
import 'package:pawid/features/map/presentation/place_choices.dart';

const _delhi = (lat: 28.6257, lon: 77.2342);

/// As ios/Runner/Places.swift answers.
Map<Object?, Object?> _hit(String name, double lat, double lon,
        {String? address,
        String? number,
        String? street,
        String? subLocality,
        String? locality = 'New Delhi'}) =>
    {
      'name': name,
      'number': number,
      'lat': lat,
      'lon': lon,
      'landmarks': <Object?>[],
      'address': address,
      'street': street,
      'subLocality': subLocality,
      'locality': locality,
      'administrativeArea': 'Delhi',
    };

void main() {
  final khan = _hit('Khan Market', 28.6003, 77.2268,
      address: 'Khan Market, Rabindra Nagar, New Delhi, 110003, Delhi, India',
      subLocality: 'Rabindra Nagar');
  final bhopal = _hit('Khan Market', 23.25, 77.41,
      address: 'Bhopal, Madhya Pradesh, India', locality: 'Bhopal');
  final cafe = _hit('Khan Market Cafe', 19.07, 72.87, locality: 'Mumbai');

  test('near places first, then only far ones called exactly so', () {
    final found = foundPlacesOf([cafe, bhopal, khan],
        text: 'khan market', near: _delhi);
    expect(found.nothingNear, isFalse);
    expect([for (final p in found.places) p.words.city],
        ['New Delhi', 'Bhopal']);
    expect(found.places.first.metres, closeTo(2900, 200));
  });

  test('nothing near: all of them, and it says so', () {
    final found =
        foundPlacesOf([cafe, bhopal], text: 'Khan Market', near: _delhi);
    expect(found.nothingNear, isTrue);
    expect(found.places, hasLength(2));
    expect(foundPlacesOf([], text: 'x', near: _delhi).nothingNear, isFalse);
  });

  test('the map shows no particular place: Apple’s order, no distance', () {
    final found = foundPlacesOf([bhopal, khan], text: 'Khan Market');
    expect(found.nothingNear, isFalse);
    expect([for (final p in found.places) p.metres], [null, null]);
    expect(found.places.first.words.city, 'Bhopal');
  });

  test('the same place twice is one row', () {
    final again = _hit('khan-market', 28.6004, 77.2269);
    expect(
        foundPlacesOf([khan, again], text: 'Khan Market', near: _delhi).places,
        hasLength(1));
  });

  test('the address is short: no name, post code or country', () {
    FoundPlace one(Map<Object?, Object?> h) =>
        foundPlacesOf([h], text: 'x', near: _delhi).places.single;
    expect(one(khan).address, 'Rabindra Nagar, New Delhi, Delhi');
    expect(
        one(_hit('Mandi House', 28.6262, 77.2325,
                address: 'Todermal Road, Mandi House, Delhi 110001, Delhi, '
                    'India'))
            .address,
        'Todermal Road, Delhi');
  });

  test('no house number in the words, also when it was searched for', () {
    final p = foundPlacesOf([
      _hit('12 MG Road', 28.62, 77.23,
          number: '12',
          street: 'MG Road',
          address: '12 MG Road, New Delhi, 110001, Delhi, India'),
    ], text: '12 MG Road', near: _delhi)
        .places
        .single;
    expect(p.name, 'MG Road');
    for (final exact in [true, false]) {
      expect(p.words.words(exact: exact).area, isNot(contains('12')));
    }
    expect(p.address, isNot(contains('12')));
    // A road that is called so keeps its number.
    expect(
        foundPlacesOf([_hit('100 Feet Road', 28.62, 77.23)],
                text: '100 feet road')
            .places
            .single
            .name,
        '100 Feet Road');
  });

  group('the question to the phone', () {
    late List<MethodCall> asked;

    void answer(WidgetTester tester, Future<Object?> Function() reply) {
      asked = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(PhonePlaceNamer.channel, (call) {
        asked.add(call);
        return reply();
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(PhonePlaceNamer.channel, null));
    }

    testWidgets('names the area only to about 5 km', (tester) async {
      answer(tester, () async => [khan]);
      final found =
          await const PhonePlaceSearch().find(' Khan Market ', near: _delhi);
      expect(found.places.single.name, 'Khan Market');
      final args = asked.single.arguments as Map;
      expect(asked.single.method, 'findPlaces');
      expect(args['text'], 'Khan Market');
      final cell = decodeGeohash(encodeGeohash(_delhi.lat, _delhi.lon,
          precision: kGeohashPrecision));
      expect(args['lat'], cell.centreLatitude);
      expect(args['lon'], cell.centreLongitude);
      expect(args['metres'], 80000);
    });

    testWidgets('names no area when the map shows none', (tester) async {
      answer(tester, () async => <Object?>[]);
      final found = await const PhonePlaceSearch().find('Goa');
      expect(found.places, isEmpty);
      expect(asked.single.arguments, {'text': 'Goa'});
    });

    testWidgets('a failed search is an error, not "no such place"',
        (tester) async {
      answer(tester, () async => throw PlatformException(code: 'lookup-failed'));
      await expectLater(const PhonePlaceSearch().find('Goa'),
          throwsA(isA<PlatformException>()));
    });
  });

  test('distances', () {
    expect([
      for (final m in [20.0, 240.0, 1440.0, 14900.0, 1509600.0]) placeDistance(m),
    ], ['50 m', '250 m', '1.4 km', '15 km', '1,510 km']);
  });
}
