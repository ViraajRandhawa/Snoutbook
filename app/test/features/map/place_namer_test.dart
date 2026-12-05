import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/map/data/place_namer.dart';

void main() {
  test('the neighbourhood and the town', () {
    expect(
        placeNameOf(
            subLocality: 'Lajpat Nagar',
            locality: 'New Delhi',
            administrativeArea: 'Delhi'),
        (area: 'Lajpat Nagar', city: 'New Delhi'));
  });

  test('an island has no town: the district stands in', () {
    expect(
        placeNameOf(
            subAdministrativeArea: 'South Andaman',
            administrativeArea: 'Andaman and Nicobar Islands'),
        (area: 'South Andaman', city: ''));
  });

  test('a neighbourhood called like its town is said once', () {
    expect(placeNameOf(subLocality: 'Shimla', locality: 'Shimla'),
        (area: 'Shimla', city: ''));
  });

  test('blank parts are no name', () {
    expect(placeNameOf(subLocality: ' ', locality: ''), isNull);
    expect(placeNameOf(), isNull);
  });
}
