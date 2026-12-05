import 'dart:math' as math;

import '../../../core/location/geohash.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/map/map_pin.dart';
import '../../../data/scan/scan_result.dart';
import '../../map/application/dog_walk.dart' show WalkPoint, metresBetween;

/// The most dogs a scan offers, beside "None of these".
const kMaxPickOptions = 6;

/// A dog whose pin is farther than this is not offered by location.
const kPickRadiusMetres = 2000.0;

/// Round 7 ([PickInputs.areaMode]): a dog anywhere in the nine ~4.9 km cells
/// around the place may be offered, so distance is valued out to this far.
const kAreaRadiusMetres = 15000.0;

/// What an owner's own pet without a pin is ranked as: it has no place to
/// measure, but it is theirs, and they are often the one scanning it.
const _ownUnpinnedMetres = 250.0;

// Distance is worth up to 1. Everything else together is worth at most 0.22,
// so it reorders dogs that live close together and never moves a dog from the
// next neighbourhood ahead of one standing here.
const _visualWeight = 0.10;
const _knownWeight = 0.05;
const _recentWeight = 0.04;
const _breedWeight = 0.03;

/// A meet this recent counts as "recent".
const _recentMeet = Duration(days: 30);

/// Everything [rankPickOptions] looks at. Nothing here leaves the phone.
class PickInputs {
  const PickInputs({
    required this.dogs,
    required this.areaScores,
    required this.candidates,
    required this.band,
    required this.uid,
    required this.now,
    this.seed = '',
    this.here,
    this.accuracyMetres = 0,
    this.pins = const [],
    this.metAt = const {},
    this.areaMode = false,
  });

  /// Round 7, no AI: every dog of the area may be offered however far it is,
  /// and the options are shown nearest first. The service's numbers (null
  /// here anyway) play no part.
  final bool areaMode;

  double get radiusMetres => areaMode ? kAreaRadiusMetres : kPickRadiusMetres;

  /// The dogs this phone can show, by id. Anything missing is never offered.
  final Map<String, Dog> dogs;

  /// `match.areaScores`: every active dog of the area (ids the receipt allows).
  final Map<String, VisualScore> areaScores;

  /// `match.candidates`, best first.
  final List<ScanCandidate> candidates;
  final ScanBand? band;

  final String? uid;
  final DateTime now;

  /// What the shown order is drawn from: the scan's id.
  final String seed;

  /// Where the dog is: the phone's exact place, the photo's, or a spot the
  /// person put on the map. Null when there is none.
  final WalkPoint? here;

  /// How far off [here] may be.
  final double accuracyMetres;

  final List<MapPin> pins;

  /// When this person last met each dog.
  final Map<String, DateTime> metAt;
}

/// The dogs to offer, at most [kMaxPickOptions]: those with the nearest pins,
/// with small nudges from the rest. One slot may go to a dog the service is
/// sure of (band high) that location did not find. With no place at all, the
/// service's own candidates are offered instead.
///
/// How a dog got in never shows: the order is drawn from the scan's and the
/// dogs' ids alone ([pickOrder]).
List<Dog> rankPickOptions(PickInputs i) {
  final here = i.here;
  final ranked = <({Dog dog, double value})>[];
  if (here != null) {
    final pinned = <String>{};
    for (final pin in i.pins) {
      if (!pin.isShownAt(i.now)) continue;
      pinned.add(pin.dogId);
      final metres = _metresToCell(pin.cell, here, i.accuracyMetres);
      if (metres > i.radiusMetres) continue;
      final dog = _offerable(i, pin.dogId);
      if (dog != null) {
        ranked.add((dog: dog, value: _value(i, dog, metres, pin.seenAt)));
      }
    }
    for (final id in i.areaScores.keys) {
      if (pinned.contains(id)) continue;
      final dog = _offerable(i, id);
      if (dog == null || i.uid == null || dog.registeredBy != i.uid) continue;
      // Pin off: offered to its own person only, and only around its area.
      final area = dog.approxGeohash;
      if (area == null || area.isEmpty) continue;
      final metres = _metresToCell(area, here, i.accuracyMetres);
      if (metres > i.radiusMetres) continue;
      ranked.add((
        dog: dog,
        value: _value(i, dog, math.max(_ownUnpinnedMetres, metres)),
      ));
    }
    ranked.sort((a, b) {
      final byValue = b.value.compareTo(a.value);
      return byValue != 0 ? byValue : a.dog.id.compareTo(b.dog.id);
    });
  }

  if (i.areaMode) {
    // Nothing but distance and the person's own history put these in order,
    // so the order may show: nearest first.
    return [for (final r in ranked.take(kMaxPickOptions)) r.dog];
  }

  if (here == null) {
    final dogs = [
      for (final c in i.candidates)
        if (isPickable(c.dog)) c.dog,
    ];
    return _shuffled(dogs.take(kMaxPickOptions), i.seed);
  }

  final near = [for (final r in ranked) r.dog];
  final first = i.candidates.firstOrNull;
  // The band is about the service's first row and nobody else.
  final top = first == null || (first.rank ?? 0) != 0 ? null : first.dog;
  final extra = i.band == ScanBand.high &&
          top != null &&
          isPickable(top) &&
          !near.take(kMaxPickOptions).any((d) => d.id == top.id)
      ? top
      : null;
  return _shuffled([
    ...near
        .where((d) => d.id != extra?.id)
        .take(extra == null ? kMaxPickOptions : kMaxPickOptions - 1),
    ?extra,
  ], i.seed);
}

/// Where [dogId] comes in the shown order of the scan [seed]: the same on
/// every look at that scan, and nothing to do with any score or distance.
int pickOrder(String seed, String dogId) {
  var h = 0x811c9dc5;
  for (final unit in '$seed/$dogId'.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  // Ids that differ only at the end still land far apart.
  h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff;
  return h ^ (h >> 16);
}

List<Dog> _shuffled(Iterable<Dog> dogs, String seed) => [...dogs]..sort((a, b) {
    final byOrder = pickOrder(seed, a.id).compareTo(pickOrder(seed, b.id));
    return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
  });

/// A dog whose person's account is gone has nobody to send a pick to, and the
/// rules refuse one.
bool isPickable(Dog dog) =>
    dog.status == 'active' && dog.registeredBy.isNotEmpty;

/// A dog may only be offered if the receipt allows picking it.
Dog? _offerable(PickInputs i, String id) {
  final dog = i.dogs[id];
  if (dog == null || !isPickable(dog)) return null;
  final allowed = i.areaScores.containsKey(id) ||
      i.candidates.any((c) => c.dog.id == id);
  return allowed ? dog : null;
}

/// Distance to the nearest place the pin could mean: older pins are whole
/// cells up to a kilometre wide, and a vague fix could be anywhere around it.
double _metresToCell(String geohash, WalkPoint here, double accuracy) =>
    metresToGeohash(geohash, here, accuracy);

/// Metres from [here] to the nearest point of the cell [geohash], less
/// [accuracy]: never below 0.
double metresToGeohash(String geohash, WalkPoint here, [double accuracy = 0]) {
  final cell = decodeGeohash(geohash);
  final lat = here.lat.clamp(cell.south, cell.north);
  final lon = here.lon.clamp(cell.west, cell.east);
  final metres = metresBetween(here, (lat: lat, lon: lon));
  return math.max(0, metres - math.max(0, accuracy));
}

double _value(PickInputs i, Dog dog, double metres, [DateTime? seenAt]) {
  // 1 at the pin, about 0.7 at 100 m and 0.2 at 1 km (2 km pick radius), 0 at
  // the edge. A distance-from-the-scan falloff, not the 100 m circle the map
  // draws: a dog is often a street or two from its pin (round 8 review).
  final distance = 1 -
      math.log(1 + metres / 50) / math.log(1 + i.radiusMetres / 50);
  var value = math.max(0.0, distance);

  final visual = i.areaScores[dog.id] ??
      i.candidates
          .where((c) => c.dog.id == dog.id)
          .map((c) => (score: c.score, breedAgreement: c.breedAgreement))
          .firstOrNull;
  // 0.4 is what two different dogs score; 0.9 is a sure same dog.
  final score = visual?.score;
  if (score != null) {
    value += _visualWeight * ((score - 0.4) / 0.5).clamp(0.0, 1.0);
  }
  if (visual?.breedAgreement case final b?) {
    value += _breedWeight * b.clamp(0.0, 1.0);
  }
  final met = i.metAt[dog.id];
  if (met != null || (i.uid != null && dog.registeredBy == i.uid)) {
    value += _knownWeight;
  }
  if (met != null && i.now.difference(met) <= _recentMeet) {
    value += _recentWeight;
  }
  // Round 7: a pin placed or moved lately is a dog that is about.
  if (i.areaMode && seenAt != null && i.now.difference(seenAt) <= _recentMeet) {
    value += _recentWeight / 2;
  }
  return value;
}
