import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/data/map/map_pin.dart';

void main() {
  final seen = DateTime.utc(2026, 11, 1);

  MapPin street({String id = 'dog-1', DateTime? expireAt}) => MapPin(
        dogId: id,
        cell: 'tdr1v9q',
        kind: DogKind.street,
        name: 'Moti',
        seenAt: seen,
        expireAt: expireAt ?? seen.add(MapPin.lifetime),
      );

  test('reads a stored pin', () {
    final pin = MapPin.fromMap('dog-1', {
      'cell': 'tdr1v9q',
      'kind': 'street',
      'name': 'Moti',
      'seenAt': Timestamp.fromDate(seen),
      'expireAt': Timestamp.fromDate(seen.add(MapPin.lifetime)),
    })!;
    expect(pin.kind, DogKind.street);
    expect(pin.cell, 'tdr1v9q');
    expect(pin.expireAt!.isAtSameMomentAs(seen.add(MapPin.lifetime)), isTrue);
  });

  test('leaves off a pin it cannot read', () {
    expect(MapPin.fromMap('x', {'cell': 'tdr1v9q', 'kind': 'cat'}), isNull);
    expect(
      MapPin.fromMap('x', {'kind': 'pet', 'name': 'Coco'}),
      isNull,
    );
  });

  test("an older build's street pin is full strength for a week, then fades",
      () {
    final pin = street();
    expect(pin.isFadedAt(seen.add(const Duration(days: 6))), isFalse);
    expect(pin.isFadedAt(seen.add(const Duration(days: 8))), isTrue);
  });

  test('a street pin placed from where the dog lives never fades or expires',
      () {
    final pin = MapPin(
      dogId: 'dog-3',
      cell: 'tdr1v9q',
      kind: DogKind.street,
      name: 'Moti',
      seenAt: seen,
    );
    final later = seen.add(const Duration(days: 400));
    expect(pin.isShownAt(later), isTrue);
    expect(pin.isFadedAt(later), isFalse);
  });

  test("an older build's street pin is hidden once it expires", () {
    final pin = street();
    expect(pin.isShownAt(seen.add(const Duration(days: 27))), isTrue);
    expect(pin.isShownAt(seen.add(const Duration(days: 29))), isFalse);
  });

  test('a pet pin never fades or expires', () {
    final pet = MapPin(
      dogId: 'dog-2',
      cell: 'tdr1v9',
      kind: DogKind.pet,
      name: 'Coco',
      seenAt: seen,
    );
    final later = seen.add(const Duration(days: 400));
    expect(pet.isShownAt(later), isTrue);
    expect(pet.isFadedAt(later), isFalse);
  });

  test('a pin is drawn inside its cell, the same place every time', () {
    final cell = decodeGeohash('tdr1v9q');
    for (final id in ['a', 'b', 'dog-123', 'zzzzzzzzzzzzzzzzzzzz']) {
      final at = street(id: id).drawnAt;
      expect(at.lat, inInclusiveRange(cell.south, cell.north));
      expect(at.lon, inInclusiveRange(cell.west, cell.east));
      expect(street(id: id).drawnAt, at);
    }
    expect(street(id: 'a').drawnAt, isNot(street(id: 'b').drawnAt));
  });

  group('newPinFields', () {
    test('a street pin carries a server seenAt and no expiry', () {
      final f = newPinFields(
          cell: 'tdr1v9q', kind: DogKind.street, name: 'Laddu');
      expect(f['cell'], 'tdr1v9q');
      expect(f['kind'], 'street');
      expect(f['name'], 'Laddu');
      expect(f['seenAt'], isA<FieldValue>());
      expect(f.containsKey('expireAt'), isFalse);
      expect(f.containsKey('thumb'), isFalse);
    });

    test('a pet pin never expires', () {
      final f = newPinFields(
          cell: 'tdr1v9', kind: DogKind.pet, name: 'Bruno', thumb: 'x');
      expect(f.containsKey('expireAt'), isFalse);
      expect(f['thumb'], 'x');
    });

    test('a cell of the wrong precision for the kind is refused', () {
      expect(
          () => newPinFields(
              cell: 'tdr1v9', kind: DogKind.street, name: 'L'),
          throwsArgumentError);
      expect(
          () => newPinFields(
              cell: 'tdr1v9q', kind: DogKind.pet, name: 'B'),
          throwsArgumentError);
    });

    test('defaults: a street dog starts on the map, a pet does not', () {
      expect(DogKind.street.onMapByDefault, isTrue);
      expect(DogKind.pet.onMapByDefault, isFalse);
    });
  });
}
