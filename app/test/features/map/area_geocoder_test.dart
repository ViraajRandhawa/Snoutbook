import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:pawid/features/map/data/area_geocoder.dart';

final _hit = Location(latitude: 12.9, longitude: 77.6, timestamp: DateTime(2026));

void main() {
  test('no such place is null; a lookup that failed is not (sb47)', () async {
    expect(await PhoneGeocoder(lookup: (_) async => []).find('Nowhere'), isNull);
    // iPhones give one error for "no result" and "no network".
    final failing = PhoneGeocoder(
        lookup: (_) async => throw PlatformException(code: 'GeocodeAddressError'));
    await expectLater(failing.find('Nowhere'), throwsA(isA<PlatformException>()));
  });

  test('a bare locality is tried with the country when it finds nothing', () async {
    final asked = <String>[];
    final geocoder = PhoneGeocoder(lookup: (q) async {
      asked.add(q);
      if (!q.endsWith('India')) throw PlatformException(code: 'GeocodeAddressError');
      return [_hit];
    });
    expect(await geocoder.find('Koramangala'), (lat: 12.9, lon: 77.6));
    expect(asked, ['Koramangala', 'Koramangala, India']);
  });

  // Android 13 and later say nothing at all with no signal.
  testWidgets('no answer: told after one wait, not two (sb47)', (tester) async {
    var asked = 0;
    Object? error;
    unawaited(PhoneGeocoder(lookup: (_) {
      asked++;
      return Completer<List<Location>>().future;
    }).find('Koramangala').then((_) {}, onError: (Object e) => error = e));
    await tester.pump(const Duration(seconds: 9));
    expect(error, isA<TimeoutException>());
    expect(asked, 1);
    // The second wait, while there still is one.
    await tester.pump(const Duration(seconds: 9));
  });
}
