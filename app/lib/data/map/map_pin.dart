import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../stored_time.dart';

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

  /// Whether a new dog of this kind starts on the map (ADR-0023 § 5): a
  /// street dog yes, a pet only by its owner's choice.
  bool get onMapByDefault => this == DogKind.street;

  /// The geohash length of a pin written now: [kPinPrecision] for both kinds
  /// ([ADR-0033]). `firestore.rules` refuses anything finer.
  int get pinPrecision => kPinPrecision;

  /// What older builds stored for this kind: 7 for a street dog, 6 for a pet.
  int get legacyPinPrecision => this == DogKind.street
      ? kLegacyStreetPinPrecision
      : kLegacyPetPinPrecision;

  /// Whether [cell] is a pin this kind can have: today's length or the older
  /// one.
  bool isPinCell(String cell) =>
      cell.length == pinPrecision || cell.length == legacyPinPrecision;
}

/// [cell] as a pin cell of today's precision: itself if it already is one
/// (or cut down if finer), else the [kPinPrecision] cell at its centre. An
/// older pin, or a ~5 km area, becomes a start point the person can move.
String pinCellAt(String cell) {
  if (cell.length >= kPinPrecision) return cell.substring(0, kPinPrecision);
  final c = decodeGeohash(cell);
  return encodeGeohash(c.centreLatitude, c.centreLongitude,
      precision: kPinPrecision);
}

/// The radius of the circle drawn around a pin, on the map and in the picker
/// ([ADR-0033]). The pin is the spot; the circle says "around here".
const double kPinAreaMetres = 100;

/// A circle of [metres] around [lat]/[lon] as a closed GeoJSON ring of
/// [points] + 1 `[lon, lat]` pairs, in metres on the ground, so it keeps its
/// size as the map zooms.
///
/// With a [seed] (the dog's id) the circle is drawn by hand (R9-10): its
/// radius wobbles by up to about 4 %, the same way every time for one seed.
List<List<double>> circleRing(double lat, double lon,
    {double metres = kPinAreaMetres, int points = 64, String? seed}) {
  const earth = 6371008.8;
  final latR = lat * math.pi / 180;
  final dLat = metres / earth * 180 / math.pi;
  final dLon = dLat / math.cos(latR);
  // Two phases from the seed (FNV-1a), so each dog's ring is its own.
  var h = 0x811C9DC5;
  for (final c in (seed ?? '').codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  final p1 = (h & 0xFFFF) / 0xFFFF * 2 * math.pi;
  final p2 = (h >> 16) / 0xFFFF * 2 * math.pi;
  double r(double a) => seed == null
      ? 1
      : 1 + 0.025 * math.sin(2 * a + p1) + 0.015 * math.sin(3 * a + p2);
  return List.generate(points + 1, (i) {
    final a = 2 * math.pi * (i % points) / points;
    return [
      lon + dLon * r(a) * math.cos(a),
      lat + dLat * r(a) * math.sin(a),
    ];
  });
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
/// The cell is the whole position: the spot the dog's person chose, to about
/// 20 m ([kPinPrecision]); older pins are coarser (6 or 7). The map draws the
/// pin at the cell's centre with a [kPinAreaMetres] circle around it.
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
        dateOf(seenAt) == null) {
      return null;
    }
    final expireAt = d['expireAt'];
    return MapPin(
      dogId: id,
      cell: cell,
      kind: kind,
      name: name,
      seenAt: dateOf(seenAt)!,
      thumb: d['thumb'] is String ? d['thumb'] as String : null,
      expireAt: dateOf(expireAt),
    );
  }

  /// Past `expireAt` the app hides the pin itself; Firestore's TTL deletes it
  /// some time later.
  bool isShownAt(DateTime now) => expireAt == null || now.isBefore(expireAt!);

  bool isFadedAt(DateTime now) =>
      expireAt != null &&
      kind == DogKind.street &&
      now.difference(seenAt) > fadeAfter;

  /// Where the map draws the pin: the centre of its cell, so the pin and its
  /// circle sit where the person put them ([ADR-0033]). Dogs sharing a cell
  /// are moved apart by at most ~3 m, by an amount fixed by the dog's id, so
  /// each can still be tapped when zoomed right in.
  ({double lat, double lon}) get drawnAt {
    final c = decodeGeohash(cell);
    final h = _stableHash(dogId);
    // ±1.5 m each way: 1.5 m is 1.35e-5 degrees of latitude.
    const nudge = 1.35e-5;
    final dy = ((h & 0xff) / 255 - 0.5) * 2 * nudge;
    final dx = (((h >> 8) & 0xff) / 255 - 0.5) * 2 * nudge /
        math.cos(c.centreLatitude * math.pi / 180);
    return (lat: c.centreLatitude + dy, lon: c.centreLongitude + dx);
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
