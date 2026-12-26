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
    expect([for (final p in found.places) p.city],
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
    expect(found.places.first.city, 'Bhopal');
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

  test('a town in the text: the place there comes first, however far', () {
    final near = _hit('Indiranagar Cafe', 28.62, 77.23);
    final there = _hit('Indiranagar', 12.97, 77.64,
        locality: 'Bengaluru', address: 'Indiranagar, Bengaluru, India');
    final found = foundPlacesOf([near, there],
        text: 'Indiranagar, Bengaluru', near: _delhi);
    expect([for (final p in found.places) p.name],
        ['Indiranagar', 'Indiranagar Cafe']);
    expect(found.nothingNear, isFalse);
  });

  test('nothing from another continent when there is something near', () {
    final found = foundPlacesOf([
      _hit('Goa Bhavan', 28.60, 77.20),
      _hit('Goa', 15.35, 74.05),
      _hit('Goa', 13.70, 123.49),
    ], text: 'Goa', near: _delhi);
    expect([for (final p in found.places) p.at.lon], [77.20, 74.05]);
  });

  test('a guess of the phone counts only for a typing mistake', () {
    for (final (typed, name, kept) in [
      ('Mandi hose', 'Mandi House Circle', true),
      ('Koramangla', 'Koramangala', true),
      ('Indiranagra, Bengaluru', 'Indiranagar', true),
      ('Khaan Market', 'Khan Market', true),
      ('Zzyx Qwrt Nagar', 'Shiv Nagar', false),
      ('GK 2', 'GK 1', false),
      ('Rose Villa', 'Ross Island', false),
    ]) {
      final found = foundPlacesOf([
        {..._hit(name, 28.62, 77.23), 'guess': true},
      ], text: typed, near: _delhi);
      expect(found.places, hasLength(kept ? 1 : 0), reason: '$typed: $name');
    }
  });

  test('the address leaves out the floor and the shop', () {
    for (final part in [
      '12 & 13',
      'Ground Floor',
      '1st Floor',
      'Shop 2',
      'No 1/373',
      'Flat No. 4B',
      'L 112',
    ]) {
      final found = foundPlacesOf([
        _hit('Nathus', 28.62, 77.23,
            address: '$part, Babar Road, New Delhi, 110001, Delhi, India'),
      ], text: 'Nathus', near: _delhi);
      expect(found.places.single.address, startsWith('Babar Road'),
          reason: part);
    }
  });

  test('no house number, plus code or "Unnamed Road" as a name', () {
    FoundPlace? one(String name,
        {String? number, String? street, String? subLocality}) {
      final p = foundPlacesOf([
        _hit(name, 28.62, 77.23,
            number: number,
            street: street,
            subLocality: subLocality,
            address: '$name, New Delhi, 110001, Delhi, India'),
      ], text: name, near: _delhi)
          .places;
      return p.isEmpty ? null : p.single;
    }

    for (final (name, number, street, sub, shown) in [
      ('12 MG Road', '12', 'MG Road', null, 'MG Road'),
      ('12, MG Road', '12', 'MG Road', null, 'MG Road'),
      ('B-12', null, 'MG Road', null, 'MG Road'),
      ('B-12', null, null, 'Hauz Khas', 'Hauz Khas'),
      ('8-2-603/23, MG Road', null, null, null, 'MG Road'),
      ('B-12 Rose Villa', null, null, null, 'Rose Villa'),
      ('12', '12', null, null, 'New Delhi'),
      ('110001', null, null, null, 'New Delhi'),
      ('Unnamed Road', null, 'Unnamed Road', 'Hauz Khas', 'Hauz Khas'),
      ('7JVW+HG', null, null, 'Hauz Khas', 'Hauz Khas'),
      // Called so.
      ('100 Feet Road', null, '100 Feet Road', null, '100 Feet Road'),
      ('5th Block', null, null, null, '5th Block'),
      ('Sector 18', null, null, null, 'Sector 18'),
    ]) {
      final p =
          one(name, number: number, street: street, subLocality: sub);
      expect(p?.name, shown, reason: name);
      expect(p?.address, isNot(matches(RegExp('12|603|110001'))),
          reason: name);
    }
  });

  group('what the dog’s place is called', () {
    const khanMarket = FoundPlace(
      name: 'Khan Market',
      address: 'New Delhi',
      at: _delhi,
      city: 'New Delhi',
    );
    const named = (
      spot: 'Khan Market, Rabindra Nagar',
      district: 'Rabindra Nagar',
      city: 'New Delhi'
    );

    test('a street dog’s as chosen, a pet’s by its neighbourhood', () {
      final name = nameOfChosen(khanMarket, named);
      expect(name.words(exact: true), (area: 'Khan Market', city: 'New Delhi'));
      expect(name.words(exact: false),
          (area: 'Rabindra Nagar', city: 'New Delhi'));
    });

    test('no answer: a pet’s is only the town', () {
      final name = nameOfChosen(khanMarket, null);
      expect(name.words(exact: true), (area: 'Khan Market', city: 'New Delhi'));
      expect(name.words(exact: false), (area: 'New Delhi', city: ''));
    });

    test('found on a phone in Hindi, saved in English', () {
      const hindi = FoundPlace(
          name: 'खान मार्केट', address: '', at: _delhi, city: 'नई दिल्ली');
      expect(nameOfChosen(hindi, named).words(exact: true),
          (area: 'Khan Market, Rabindra Nagar', city: 'New Delhi'));
    });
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

    testWidgets('looks in India when the map shows no particular place',
        (tester) async {
      answer(tester, () async => <Object?>[]);
      final found = await const PhonePlaceSearch().find('Goa', most: 3);
      expect(found.places, isEmpty);
      expect(asked.single.arguments, {
        'text': 'Goa',
        'lat': 22.5,
        'lon': 79.0,
        'metres': 3400000.0,
        'most': 3,
      });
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
    ], [
      '50\u00A0m',
      '250\u00A0m',
      '1.4\u00A0km',
      '15\u00A0km',
      '1,510\u00A0km',
    ]);
  });
}
