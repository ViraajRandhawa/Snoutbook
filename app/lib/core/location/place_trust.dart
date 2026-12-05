/// How much a dog's place can be trusted, and why (round 8, R11,
/// [ADR-0047](../../../../docs/02-architecture/decisions/ADR-0047-place-trust.md)).
///
/// A place comes from one of six sources. Each has a fixed confidence and the
/// chip the Add Dog form shows next to the place. [judgePlace] weighs what the
/// phone knows when the form opens (camera shots, gallery photos' GPS, the
/// phone's own fix) and says which source wins, or that two of them disagree
/// by more than [kConflictMetres] and the person has to say which is right.
///
/// Everything here runs on the phone. Positions are never logged (no
/// `toString` prints one), and only a ~4.9 km cell of a place that lost a
/// conflict is ever stored ([PlaceEvidence]).
library;

import 'dart:math' as math;

import 'geohash.dart';

/// Where a dog's place came from: the dog document's `placeSource`.
enum PlaceSource {
  /// Photos taken in Snoutbook's camera just now, and the phone had a fix
  /// within [kHereAccuracyMetres], no more than [kHereMaxAge] from the shot.
  here,

  /// Gallery photos carry GPS, all within [kPhotoClusterMetres] of each other.
  photo,

  /// The person put the pin there by hand (or answered which place is right).
  pinned,

  /// Only a typed area or street, looked up on the phone's geocoder.
  typed,

  /// Only where the phone was when the photos were added: gallery photos
  /// without GPS, or a fix too rough or too old to be "here".
  upload,

  /// Two sources more than [kConflictMetres] apart and nobody has said which
  /// is right.
  conflict;

  /// The stored confidence: what a reader of the dog may assume.
  PlaceConfidence get confidence => switch (this) {
        here || photo || pinned => PlaceConfidence.high,
        typed => PlaceConfidence.medium,
        upload || conflict => PlaceConfidence.low,
      };

  /// The chip's words (spec §3.5).
  String get chip => switch (this) {
        here => 'HERE NOW',
        photo => 'FROM PHOTO',
        pinned => 'PINNED',
        typed => 'TYPED',
        upload || conflict => 'CHECK',
      };

  /// The chip's colour, as a tone the theme maps to mint, yellow or tomato.
  TrustTone get tone => switch (this) {
        here || photo => TrustTone.sure,
        pinned || typed => TrustTone.fair,
        upload || conflict => TrustTone.check,
      };

  /// The older `homeSource` value a dog with this source also carries, so
  /// builds before round 8 read it as they always did. Never null: a dog
  /// without `homeSource` gets the round 3 fix-up, which looks its area text
  /// up again and moves it, and that is not what a CHECK place needs (the
  /// area text of a round 8 dog comes from its pin). The phone's place was
  /// the old `here`.
  String get legacyHomeSource => switch (this) {
        here || upload => 'here',
        photo || pinned || conflict => 'pin',
        typed => 'area',
      };

  static PlaceSource? parse(Object? value) {
    for (final s in values) {
      if (s.name == value) return s;
    }
    return null;
  }

  /// A dog saved before round 8 has only `homeSource` (round 3) or nothing.
  /// The nearest source for it, so every dog has a trust level. A dog with
  /// an area cell and no `homeSource` was placed wherever the phone was.
  static PlaceSource? ofLegacy(String? homeSource, {required bool hasPlace}) =>
      switch (homeSource) {
        'here' => here,
        'pin' || 'checked' => pinned,
        'area' => typed,
        _ => hasPlace ? upload : null,
      };
}

/// The dog document's `placeConfidence`.
enum PlaceConfidence {
  high,
  medium,
  low;

  static PlaceConfidence? parse(Object? value) {
    for (final c in values) {
      if (c.name == value) return c;
    }
    return null;
  }
}

/// The chip colours: mint, yellow, tomato.
enum TrustTone { sure, fair, check }

/// A fix counts as "here now" only this sharp...
const double kHereAccuracyMetres = 100;

/// ...and only this close in time to a shot from Snoutbook's camera.
const Duration kHereMaxAge = Duration(minutes: 2);

/// Gallery photos agree on a place when they are all this close together.
const double kPhotoClusterMetres = 1000;

/// Two sources further apart than this disagree, and the person is asked.
const double kConflictMetres = 5000;

/// A point on the map. No `toString`: it must not end up in a log.
typedef PlacePoint = ({double lat, double lon});

/// Straight-line (great-circle) distance in metres.
double placeMetres(PlacePoint a, PlacePoint b) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat);
  final dLon = rad(b.lon - a.lon);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.lat)) *
          math.cos(rad(b.lat)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)).toDouble());
}

/// What one photo says about the place, read before its EXIF was stripped.
class PhotoClue {
  const PhotoClue({required this.fromCamera, this.takenAt, this.gps});

  /// Taken now in Snoutbook's camera (else picked from the library).
  final bool fromCamera;

  /// When it was taken, if anything says.
  final DateTime? takenAt;

  /// Library only: where it was taken.
  final PlacePoint? gps;
}

/// The phone's own position, from the location service.
class PhoneClue {
  const PhoneClue(
      {required this.point, required this.accuracyMetres, required this.at});

  final PlacePoint point;
  final double accuracyMetres;

  /// When the fix was taken.
  final DateTime at;
}

/// One candidate place and the source it would have.
class PlaceCandidate {
  const PlaceCandidate(this.point, this.source);

  final PlacePoint point;
  final PlaceSource source;

  @override
  bool operator ==(Object other) =>
      other is PlaceCandidate &&
      other.point == point &&
      other.source == source;

  @override
  int get hashCode => Object.hash(point, source);

  @override
  String toString() => 'PlaceCandidate(${source.name})';
}

/// What [judgePlace] decided.
class PlaceJudgement {
  const PlaceJudgement._(this.place, this.question);

  static const none = PlaceJudgement._(null, null);

  /// The place the form starts with, or null when the phone knows nothing.
  /// For a conflict, the place kept unless the person picks [question].
  final PlaceCandidate? place;

  /// A conflict's other place: the one the form asks about ("Photo taken in
  /// {place}. Does {name} live there?"). Null when there is no conflict.
  final PlaceCandidate? question;

  bool get isConflict => question != null;

  /// The source to show and store while nothing is answered.
  PlaceSource? get source =>
      place == null ? null : (isConflict ? PlaceSource.conflict : place!.source);

  @override
  String toString() =>
      'PlaceJudgement(${source?.name}, question: ${question?.source.name})';
}

/// Weighs what the phone knows about where the dog lives (spec §3.5):
///
/// 1. Gallery photos with GPS more than [kPhotoClusterMetres] apart disagree
///    with each other: the key photo's place is kept and the farthest is
///    asked about.
/// 2. A camera shot with a sharp, fresh phone fix is [PlaceSource.here].
/// 3. Gallery GPS that agrees is [PlaceSource.photo].
/// 4. The phone's fix alone is [PlaceSource.upload].
/// 5. "Here" (or the phone) and the photos' GPS more than [kConflictMetres]
///    apart: the phone's place is kept and the photo's is asked about (Tim).
///
/// [photos] are in display order (the key photo first).
PlaceJudgement judgePlace(
    {required List<PhotoClue> photos, PhoneClue? phone}) {
  final gps = [
    for (final p in photos)
      if (!p.fromCamera && p.gps != null) p.gps!,
  ];

  // 1. The photos among themselves.
  if (gps.length > 1) {
    final anchor = gps.first;
    var far = anchor;
    var farMetres = 0.0;
    for (final g in gps.skip(1)) {
      final m = placeMetres(anchor, g);
      if (m > farMetres) {
        far = g;
        farMetres = m;
      }
    }
    if (farMetres > kPhotoClusterMetres) {
      return PlaceJudgement._(PlaceCandidate(anchor, PlaceSource.photo),
          PlaceCandidate(far, PlaceSource.photo));
    }
  }
  final photoPlace = gps.isEmpty
      ? null
      : PlaceCandidate(_centre(gps), PlaceSource.photo);

  // 2. and 4. The phone.
  PlaceCandidate? phonePlace;
  if (phone != null) {
    final here = phone.accuracyMetres <= kHereAccuracyMetres &&
        photos.any((p) =>
            p.fromCamera &&
            p.takenAt != null &&
            p.takenAt!.difference(phone.at).abs() <= kHereMaxAge);
    phonePlace = PlaceCandidate(
        phone.point, here ? PlaceSource.here : PlaceSource.upload);
  }

  // 5. Both.
  if (photoPlace != null && phonePlace != null) {
    if (placeMetres(photoPlace.point, phonePlace.point) > kConflictMetres) {
      return PlaceJudgement._(phonePlace, photoPlace);
    }
    // They agree. "Here now" is the sharper of the two; a rough fix that
    // agrees with the photos only confirms them.
    return PlaceJudgement._(
        phonePlace.source == PlaceSource.here ? phonePlace : photoPlace, null);
  }
  final only = photoPlace ?? phonePlace;
  return only == null ? PlaceJudgement.none : PlaceJudgement._(only, null);
}

/// A place already held (typed in the map sheet's search, or carried over
/// from a scan), checked against the photos' GPS: more than
/// [kConflictMetres] apart and the person is asked, keeping [held] unless
/// they pick the photo's place.
PlaceJudgement judgeHeld(PlaceCandidate held,
    {required List<PhotoClue> photos}) {
  final gps = [
    for (final p in photos)
      if (!p.fromCamera && p.gps != null) p.gps!,
  ];
  if (gps.isEmpty) return PlaceJudgement._(held, null);
  final photoPlace = PlaceCandidate(_centre(gps), PlaceSource.photo);
  if (placeMetres(held.point, photoPlace.point) > kConflictMetres) {
    return PlaceJudgement._(held, photoPlace);
  }
  return PlaceJudgement._(held, null);
}

/// A place typed in the map sheet's search: [judgeHeld] as [PlaceSource.typed].
PlaceJudgement judgeTyped(PlacePoint typed, {required List<PhotoClue> photos}) =>
    judgeHeld(PlaceCandidate(typed, PlaceSource.typed), photos: photos);

/// The source a conflict's answer is stored with: the side the person
/// picked. The phone's rough place, once the person says it is right, is
/// theirs to vouch for, like a pin they put down.
PlaceSource answeredSource(PlaceCandidate picked) =>
    picked.source == PlaceSource.upload ? PlaceSource.pinned : picked.source;

/// The evidence a dog keeps when its place won a conflict, or while one is
/// open: the other side's source and its ~4.9 km cell, never finer. Stored
/// as the dog's `placeEvidence`.
class PlaceEvidence {
  const PlaceEvidence({required this.source, required this.geohash})
      : assert(geohash.length == kGeohashPrecision);

  factory PlaceEvidence.of(PlaceCandidate other) => PlaceEvidence(
      source: other.source,
      geohash: encodeGeohash(other.point.lat, other.point.lon,
          precision: kGeohashPrecision));

  final PlaceSource source;
  final String geohash;

  Map<String, Object> toMap() => {'source': source.name, 'geohash': geohash};

  static PlaceEvidence? fromMap(Object? data) {
    if (data is! Map) return null;
    final source = PlaceSource.parse(data['source']);
    final geohash = data['geohash'];
    if (source == null ||
        geohash is! String ||
        geohash.length != kGeohashPrecision) {
      return null;
    }
    return PlaceEvidence(source: source, geohash: geohash);
  }

  @override
  bool operator ==(Object other) =>
      other is PlaceEvidence &&
      other.source == source &&
      other.geohash == geohash;

  @override
  int get hashCode => Object.hash(source, geohash);
}

PlacePoint _centre(List<PlacePoint> points) {
  var lat = 0.0, lon = 0.0;
  for (final p in points) {
    lat += p.lat;
    lon += p.lon;
  }
  return (lat: lat / points.length, lon: lon / points.length);
}
