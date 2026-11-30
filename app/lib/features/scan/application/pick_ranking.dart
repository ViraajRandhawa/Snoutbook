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

/// The service's answer about one dog of the area, or one ranked candidate.
typedef VisualScore = ({double? score, double? breedAgreement});

/// Everything [rankPickOptions] looks at. Nothing here leaves the phone.
class PickInputs {
  const PickInputs({
    required this.dogs,
    required this.areaScores,
    required this.candidates,
    required this.band,
    required this.uid,
    required this.now,
    this.here,
    this.accuracyMetres = 0,
    this.scanCell,
    this.pins = const [],
    this.metAt = const {},
  });

  /// The dogs this phone can show, by id. Anything missing is never offered.
  final Map<String, Dog> dogs;

  /// `match.areaScores`: every active dog of the area (ids the receipt allows).
  final Map<String, VisualScore> areaScores;

  /// `match.candidates`, best first.
  final List<ScanCandidate> candidates;
  final ScanBand? band;

  final String? uid;
  final DateTime now;

  /// Where the dog is: the phone's exact place, the photo's, or a spot the
  /// person put on the map. Null when there is none.
  final WalkPoint? here;

  /// How far off [here] may be.
  final double accuracyMetres;

  /// The geohash-5 cell the scan sent, for the owner's own unpinned pets.
  final String? scanCell;
  final List<MapPin> pins;

  /// When this person last met each dog.
  final Map<String, DateTime> metAt;
}

/// The dogs to offer, in the order to show them: nearest pin first, with small
/// nudges from the rest. At most [kMaxPickOptions].
///
/// One slot, the last, may go to a dog the service is sure of (band high) that
/// location did not find. With no place at all, the service's own candidates
/// are offered instead, in an order that says nothing about its ranking.
List<Dog> rankPickOptions(PickInputs i) {
  final here = i.here;
  final ranked = <({Dog dog, double value})>[];
  if (here != null) {
    final pinned = <String>{};
    for (final pin in i.pins) {
      if (!pin.isShownAt(i.now)) continue;
      pinned.add(pin.dogId);
      final metres = _metresTo(pin, here, i.accuracyMetres);
      if (metres > kPickRadiusMetres) continue;
      final dog = _offerable(i, pin.dogId);
      if (dog != null) ranked.add((dog: dog, value: _value(i, dog, metres)));
    }
    for (final id in i.areaScores.keys) {
      if (pinned.contains(id)) continue;
      final dog = _offerable(i, id);
      if (dog == null || i.uid == null || dog.registeredBy != i.uid) continue;
      // Pin off: offered to its own person only, and only around its area.
      if (dog.approxGeohash != i.scanCell) continue;
      ranked.add((dog: dog, value: _value(i, dog, _ownUnpinnedMetres)));
    }
    ranked.sort((a, b) {
      final byValue = b.value.compareTo(a.value);
      return byValue != 0 ? byValue : a.dog.id.compareTo(b.dog.id);
    });
  }

  if (here == null) {
    final dogs = [
      for (final c in i.candidates)
        if (c.dog.status == 'active') c.dog,
    ]..sort((a, b) => a.id.compareTo(b.id));
    return dogs.take(kMaxPickOptions).toList();
  }

  final near = [for (final r in ranked) r.dog];
  final top = i.candidates.isEmpty ? null : i.candidates.first.dog;
  final extra = i.band == ScanBand.high &&
          top != null &&
          top.status == 'active' &&
          !near.take(kMaxPickOptions).any((d) => d.id == top.id)
      ? top
      : null;
  return [
    ...near
        .where((d) => d.id != extra?.id)
        .take(extra == null ? kMaxPickOptions : kMaxPickOptions - 1),
    ?extra,
  ];
}

/// A dog may only be offered if the receipt allows picking it.
Dog? _offerable(PickInputs i, String id) {
  final dog = i.dogs[id];
  if (dog == null || dog.status != 'active') return null;
  final allowed = i.areaScores.containsKey(id) ||
      i.candidates.any((c) => c.dog.id == id);
  return allowed ? dog : null;
}

/// Distance to the nearest place the pin could mean: older pins are whole
/// cells up to a kilometre wide, and a vague fix could be anywhere around it.
double _metresTo(MapPin pin, WalkPoint here, double accuracy) {
  final cell = decodeGeohash(pin.cell);
  final lat = here.lat.clamp(cell.south, cell.north);
  final lon = here.lon.clamp(cell.west, cell.east);
  final metres = metresBetween(here, (lat: lat, lon: lon));
  return math.max(0, metres - math.max(0, accuracy));
}

double _value(PickInputs i, Dog dog, double metres) {
  // 1 at the pin, 0.6 at 200 m, 0.2 at 1 km, 0 at the edge of the radius.
  final distance = 1 -
      math.log(1 + metres / 50) / math.log(1 + kPickRadiusMetres / 50);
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
  return value;
}
