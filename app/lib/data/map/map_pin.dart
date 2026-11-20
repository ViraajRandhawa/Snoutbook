import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/location/geohash.dart';

/// Street dog or pet ([ADR-0023] § 4). Stored on the dog as `kind` and copied
/// onto its map pin.
enum DogKind {
  street,
  pet;

  static DogKind? parse(Object? value) => switch (value) {
        'street' => DogKind.street,
        'pet' => DogKind.pet,
        _ => null,
      };

  /// The geohash length of this kind's pin: a street (~150 m) or an area
  /// (~1.2 x 0.6 km). `firestore.rules` refuses any other length.
  /// Whether a new dog of this kind starts on the map (ADR-0023 § 5): a
  /// street dog yes, a pet only by its owner's choice.
  bool get onMapByDefault => this == DogKind.street;

  int get pinPrecision =>
      this == DogKind.street ? kStreetPinPrecision : kPetPinPrecision;
}

/// The fields of a pin placed now, for a batch write. `seenAt` is the server's
/// time, as the rules require. Since round 3 a pin is where the dog lives
/// (its profile's area, or a pin dropped by hand), not a sighting, so it has no
/// `expireAt` and stays until its owner moves or removes it.
///
/// Throws [ArgumentError] for a cell of the wrong length, so nothing finer
/// than the kind's cell can be written even by mistake.
Map<String, Object?> newPinFields({
  required String cell,
  required DogKind kind,
  required String name,
  String? thumb,
}) {
  if (cell.length != kind.pinPrecision) {
    throw ArgumentError.value(cell, 'cell', 'must be ${kind.pinPrecision} long');
  }
  return {
    'cell': cell,
    'kind': kind.name,
    'name': name,
    'thumb': ?thumb,
    'seenAt': FieldValue.serverTimestamp(),
  };
}

/// One dog on the map: `mapPins/{dogId}` ([data model § mapPins]).
///
/// The cell is the whole position. Nothing finer exists anywhere, so the map
/// draws the pin inside the cell, never "at" the dog.
class MapPin {
  const MapPin({
    required this.dogId,
    required this.cell,
    required this.kind,
    required this.name,
    required this.seenAt,
    this.thumb,
    this.expireAt,
  });

  /// A street sighting from an older build (one with `expireAt`) is full
  /// strength for a week, then fades ([ADR-0023] § 6)…
  static const fadeAfter = Duration(days: 7);

  /// …and is gone 28 days after it was placed. Pins placed since round 3
  /// have no expiry and never fade ([ADR-0028]).
  static const lifetime = Duration(days: 28);

  final String dogId;
  final String cell;
  final DogKind kind;
  final String name;
  final DateTime seenAt;
  final String? thumb;

  /// Street pins from older builds only. Pets and round-3 pins don't expire.
  final DateTime? expireAt;

  /// Null for a document this version can't read (an unknown kind, a missing
  /// field): it is left off the map rather than drawn wrong.
  static MapPin? fromMap(String id, Map<String, dynamic> d) {
    final kind = DogKind.parse(d['kind']);
    final cell = d['cell'];
    final name = d['name'];
    final seenAt = d['seenAt'];
    if (kind == null ||
        cell is! String ||
        cell.isEmpty ||
        name is! String ||
        seenAt is! Timestamp) {
      return null;
    }
    final expireAt = d['expireAt'];
    return MapPin(
      dogId: id,
      cell: cell,
      kind: kind,
      name: name,
      seenAt: seenAt.toDate(),
      thumb: d['thumb'] is String ? d['thumb'] as String : null,
      expireAt: expireAt is Timestamp ? expireAt.toDate() : null,
    );
  }

  /// Past `expireAt` the app hides the pin itself; Firestore's TTL deletes it
  /// some time later.
  bool isShownAt(DateTime now) => expireAt == null || now.isBefore(expireAt!);

  bool isFadedAt(DateTime now) =>
      expireAt != null &&
      kind == DogKind.street &&
      now.difference(seenAt) > fadeAfter;

  /// Where the map draws the pin: inside the cell, nudged off the centre by an
  /// amount fixed by the dog's id, so dogs sharing a cell don't sit on one
  /// point. It never leaves the cell, so it says nothing the cell doesn't.
  ({double lat, double lon}) get drawnAt {
    final c = decodeGeohash(cell);
    final h = _stableHash(dogId);
    // Up to 30 % of the cell from its centre, either way.
    final dx = ((h & 0xff) / 255 - 0.5) * 0.6;
    final dy = (((h >> 8) & 0xff) / 255 - 0.5) * 0.6;
    return (
      lat: c.centreLatitude + dy * (c.north - c.south),
      lon: c.centreLongitude + dx * (c.east - c.west),
    );
  }

  /// FNV-1a: the same on every run and platform, unlike [String.hashCode].
  static int _stableHash(String s) {
    var h = 0x811c9dc5;
    for (final unit in s.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    return h;
  }
}
