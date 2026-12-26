import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/presentation/location_picker.dart'
    show placeText;

String _text(PlaceName? name, {required bool exact}) {
  final w = name!.words(exact: exact);
  return placeText(w.area, w.city);
}

String _bare(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

class _Fixed implements PlaceNamer {
  _Fixed(this.name);
  final PlaceName? name;

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async => name;
}

void main() {
  // What Apple answered on 26 December 2026 for 85 known public places in
  // India, and the words somebody standing there would accept, written down
  // before the answers were in (two spellings of Apple's were added after:
  // Lokhandewala, Kochi Fort). The rule was made with the first 53; the others
  // only check it (`toCheck`).
  group('Apple’s own answers', () {
    final places = (jsonDecode(
                File('test/features/map/apple_places.json').readAsStringSync())
            as List)
        .cast<Map<String, dynamic>>();

    PlaceName? nameOf(Map<String, dynamic> p) =>
        placeNameOfParts((p['parts'] as Map).cast<String, Object?>());

    bool right(Map<String, dynamic> p, String words) =>
        (p['accept'] as List).any((a) => _bare(words).contains(_bare('$a')));

    for (final p in places) {
      test('${p['place']}', () {
        final name = nameOf(p);
        expect(_text(name, exact: true), p['street'], reason: 'street dog');
        expect(_text(name, exact: false), p['pet'], reason: 'pet');
      });
    }

    test('most are right, far more than with the district alone', () {
      int count(bool toCheck, String Function(Map<String, dynamic>) words) =>
          places
              .where((p) => p['toCheck'] == toCheck && right(p, words(p)))
              .length;
      String now(Map<String, dynamic> p) => _text(nameOf(p), exact: true);
      String before(Map<String, dynamic> p) => p['today'] as String;
      expect(places.where((p) => p['toCheck'] == true), hasLength(32));
      expect((count(false, before), count(true, before)), (22, 17));
      expect(count(false, now), greaterThanOrEqualTo(47));
      expect(count(true, now), greaterThanOrEqualTo(29));
    });
  });

  test('Hero (Vortex, 26 Dec): the station around the corner, not the park '
      'nor the district 1.5 km away', () {
    final name = placeNameOf(
      landmarks: ['Mandi House Gol Chakkar Park'],
      stops: ['Mandi House Stop', 'Mandi House Station'],
      sights: ['Mandi House Gol Chakkar Park'],
      address: 'Mandi House Gol Chakkar Park, Mandi House Circle, '
          'Connaught Place, New Delhi, 110001, Delhi, India',
      street: 'Mandi House Circle',
      subLocality: 'Connaught Place',
      locality: 'New Delhi',
      administrativeArea: 'Delhi',
    );
    expect(_text(name, exact: true), 'Mandi House, New Delhi');
    expect(_text(name, exact: false), 'Connaught Place, New Delhi');
  });

  test('a house number never gets into the words', () {
    for (final address in [
      '371, KHB Colony, 5th Cross Road, Block 5, Koramangala, Bengaluru, '
          '560095, Karnataka, India',
      'KHB Colony, 371, Bengaluru, 560095, Karnataka, India',
      'KHB Colony, 8-2-603/23/13, Bengaluru, 560095, Karnataka, India',
    ]) {
      final name = placeNameOf(
        address: address,
        street: 'KHB Colony',
        locality: 'Bengaluru',
        administrativeArea: 'Karnataka',
      );
      for (final exact in [true, false]) {
        expect(_text(name, exact: exact), isNot(contains('371')));
        expect(_text(name, exact: exact), isNot(contains('603')));
      }
    }
  });

  test('a police, bus or fire station gives no name', () {
    for (final stop in [
      'Indiranagara Police Station',
      'Jayanagara Bus Station',
      'Tower 3 / Cyber City Metro Station',
      'Auto Stand',
      'Mandi House Stop',
    ]) {
      expect(
          placeNameOf(
              stops: [stop], subLocality: 'Domlur', locality: 'Bengaluru'),
          (spot: 'Domlur', district: 'Domlur', city: 'Bengaluru'),
          reason: stop);
    }
  });

  test('a stop with no name of its own gives none', () {
    for (final stop in ['Metro Station', 'Railway Station', 'Taxi Station']) {
      expect(
          placeNameOf(
              stops: [stop], subLocality: 'Domlur', locality: 'Bengaluru'),
          (spot: 'Domlur', district: 'Domlur', city: 'Bengaluru'),
          reason: stop);
    }
  });

  test('a station called like its town keeps the word station', () {
    final name = placeNameOf(
        stops: ['Jaipur Railway Station'],
        street: 'Station Road',
        subLocality: 'Gopalbari',
        locality: 'Jaipur');
    expect(name?.spot, 'Jaipur Station');
  });

  test('a neighbourhood may have a street in its name', () {
    final name = placeNameOf(
        address: '12, Park Street, Park Street Area, Kolkata, 700016, '
            'West Bengal, India',
        street: 'Park Street',
        locality: 'Kolkata');
    expect(_text(name, exact: false), 'Park Street Area, Kolkata');
  });

  test('a pet is never called after its street or building', () {
    for (final (address, street) in [
      ('12 MG Road, Pune, 411001, Maharashtra, India', 'MG Road'),
      ('MG Road, Pune, 411001, Maharashtra, India', 'MG Road'),
      ('14, Shanti Lane, Pune, 411001, Maharashtra, India', null),
      ('Rose Villa, Pune, 411001, Maharashtra, India', 'Rose Villa'),
      ('B-12 Rose Villa, Pune, 411001, Maharashtra, India', 'Rose Villa'),
    ]) {
      final name = placeNameOf(
          address: address,
          street: street,
          locality: 'Pune',
          administrativeArea: 'Maharashtra');
      expect(_text(name, exact: false), 'Pune', reason: address);
    }
  });

  group('wider words, for a dog that became a pet or left the map', () {
    const mandi =
        (spot: 'Mandi House', district: 'Connaught Place', city: 'New Delhi');
    const cell = 'ttnfv2u8';
    Future<PlaceWords> wider(PlaceName? name, String area,
            {String? at = cell}) =>
        widerWords(_Fixed(name), cell: at, words: (area: area, city: 'New Delhi'));

    test('the phone’s own words become the neighbourhood', () async {
      expect(await wider(mandi, 'Mandi House'),
          (area: 'Connaught Place', city: 'New Delhi'));
    });

    test('a person’s words and an older neighbourhood stay', () async {
      for (final area in ['Behind the tea stall', 'Connaught Place', '']) {
        expect(await wider(mandi, area), (area: area, city: 'New Delhi'));
      }
    });

    test('a place chosen in the search always becomes the neighbourhood',
        () async {
      expect(
          await widerWords(_Fixed(mandi),
              cell: cell,
              words: (area: 'Khan Market', city: 'New Delhi'),
              searched: true),
          (area: 'Connaught Place', city: 'New Delhi'));
    });

    test('no answer: nothing that could be the exact spot is left', () async {
      expect(await wider(null, 'Babar Road, Connaught Place'),
          (area: 'Connaught Place', city: 'New Delhi'));
      expect(await wider(null, 'Mandi House'), (area: 'New Delhi', city: ''));
      expect(await wider(mandi, 'Mandi House', at: null),
          (area: 'New Delhi', city: ''));
    });
  });

  test('words too long to save are cut between names, not inside one', () {
    const long = 'Jawaharlal Nehru Memorial Botanical Garden';
    expect(
        placeNameOf(
                landmarks: [long],
                subLocality: 'Sampangi Rama Nagar Extension',
                locality: 'Bengaluru')
            ?.spot,
        long);
  });

  group('Android: no landmarks, no address', () {
    test('a road without a name is no road', () {
      final name = placeNameOf(
          street: 'Unnamed Road',
          subLocality: 'Lajpat Nagar',
          locality: 'New Delhi');
      expect(_text(name, exact: true), 'Lajpat Nagar, New Delhi');
    });

    test('the road and the neighbourhood', () {
      final name = placeNameOf(
          street: 'Babar Road',
          subLocality: 'Connaught Place',
          locality: 'New Delhi',
          administrativeArea: 'Delhi');
      expect(_text(name, exact: true),
          'Babar Road, Connaught Place, New Delhi');
      expect(_text(name, exact: false), 'Connaught Place, New Delhi');
    });

    test('the neighbourhood and the town', () {
      expect(
          placeNameOf(
              subLocality: 'Lajpat Nagar',
              locality: 'New Delhi',
              administrativeArea: 'Delhi'),
          (
            spot: 'Lajpat Nagar',
            district: 'Lajpat Nagar',
            city: 'New Delhi'
          ));
    });

    test('an island has no town: the district stands in', () {
      final name = placeNameOf(
          subAdministrativeArea: 'South Andaman',
          administrativeArea: 'Andaman and Nicobar Islands');
      expect(name!.words(exact: true), (area: 'South Andaman', city: ''));
      expect(name.words(exact: false), (area: 'South Andaman', city: ''));
    });

    test('a neighbourhood called like its town is said once', () {
      final name = placeNameOf(subLocality: 'Shimla', locality: 'Shimla');
      expect(name!.words(exact: true), (area: 'Shimla', city: ''));
    });

    test('blank parts are no name', () {
      expect(placeNameOf(subLocality: ' ', locality: ''), isNull);
      expect(placeNameOf(), isNull);
    });
  });

  group('the iPhone', () {
    late List<MethodCall> asked;

    void answer(Future<Object?> Function() reply) {
      asked = [];
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(PhonePlaceNamer.channel, (call) {
        asked.add(call);
        return reply();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(
          PhonePlaceNamer.channel, null));
    }

    testWidgets('asks ios/Runner/Places.swift and reads its landmark',
        (tester) async {
      answer(() async => {
            'landmarks': ['Mandi House'],
            'stops': ['Mandi House Station'],
            'sights': <String>[],
            'subLocality': 'Connaught Place',
            'locality': 'New Delhi',
          });
      final name = await PhonePlaceNamer().nameOf(28.6257, 77.2342);
      debugDefaultTargetPlatformOverride = null;
      expect(asked.single.method, 'placeParts');
      // The middle of the pin's cell, so that a saved pin gets the same answer.
      final at = asked.single.arguments as Map;
      final cell = decodeGeohash(encodeGeohash(28.6257, 77.2342, precision: 8));
      expect(at, {'lat': cell.centreLatitude, 'lon': cell.centreLongitude});
      expect(name?.spot, 'Mandi House');
    });

    testWidgets('no name when the lookup fails or finds nothing',
        (tester) async {
      answer(() async => throw PlatformException(code: 'lookup-failed'));
      expect(await PhonePlaceNamer().nameOf(0, 0), isNull);
      answer(() async => null);
      expect(await PhonePlaceNamer().nameOf(0, 0), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
