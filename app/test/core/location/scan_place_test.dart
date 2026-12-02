import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/features/scan/application/pick_round.dart';

void main() {
  test('a place sends five characters and never prints its position', () {
    final place = ScanPlace.ofCell('tf343vr2');
    expect(place.geohash, 'tf343');
    expect(place.isExact, isTrue);
    expect(place.toString(), isNot(contains('${place.lat}')));
  });

  test('a fix too coarse to measure from is not exact', () {
    const place = ScanPlace(lat: 13, lon: 80.2, accuracyMetres: 3000);
    expect(place.isExact, isFalse);
  });

  test('the cell and its eight neighbours', () {
    final cells = cellsAround('tf343');
    expect(cells, hasLength(9));
    expect(cells, contains('tf343'));
    expect(cells.every((c) => c.length == 5), isTrue);
  });
}
