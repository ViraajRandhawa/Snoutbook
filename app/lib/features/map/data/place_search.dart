import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/text_limits.dart';
import '../../../core/location/geohash.dart';
import '../../../core/location/place_trust.dart' show placeMetres;
import 'place_namer.dart';

/// A place somebody can choose in the search.
@immutable
class FoundPlace {
  const FoundPlace({
    required this.name,
    required this.address,
    required this.at,
    required this.words,
    this.metres,
  });

  /// "Khan Market".
  final String name;

  /// Where that is, without the name, the post code and the country: "Rabindra
  /// Nagar, New Delhi". It tells two places of one name apart.
  final String address;

  final ({double lat, double lon}) at;

  /// What the dog's place is called when this one is chosen.
  final PlaceName words;

  /// How far it is from where the map was; null when the map showed no
  /// particular place.
  final double? metres;
}

/// [places] in the order to show. [nothingNear]: there was a place to search
/// around, and all of these are far from it.
typedef FoundPlaces = ({List<FoundPlace> places, bool nothingNear});

/// Finds a place somebody types ("Khan Market") with the phone's own map
/// service: free, no key, and nothing of ours is stored. The text goes to
/// Apple or Google as any Maps search would, with the area the map shows, to
/// about 5 km ([_roughly]).
abstract class PlaceSearch {
  /// The places called like [text], those around [near] first. Empty when
  /// there are none; throws when the search failed.
  Future<FoundPlaces> find(String text, {({double lat, double lon})? near});
}

/// Further than this from the middle of the map is not near: a big city from
/// one side to the other.
const kNearMetres = 40000.0;

class PhonePlaceSearch implements PlaceSearch {
  const PhonePlaceSearch();

  static const _timeout = Duration(seconds: 10);

  @override
  Future<FoundPlaces> find(String text,
      {({double lat, double lon})? near}) async {
    final q = text.trim();
    if (q.isEmpty) return (places: const <FoundPlace>[], nothingNear: false);
    final around = near == null ? null : _roughly(near);
    final hits = await PhonePlaceNamer.channel
        .invokeListMethod<Map<Object?, Object?>>('findPlaces', {
      'text': q,
      if (around != null) ...{
        'lat': around.lat,
        'lon': around.lon,
        'metres': 2 * kNearMetres,
      },
    }).timeout(_timeout);
    return foundPlacesOf(hits ?? const [], text: q, near: near);
  }

  /// The middle of the ~5 km cell: enough to find what is near, and no more
  /// than the search needs to know about where somebody is.
  static ({double lat, double lon}) _roughly(({double lat, double lon}) p) {
    final c = decodeGeohash(
        encodeGeohash(p.lat, p.lon, precision: kGeohashPrecision));
    return (lat: c.centreLatitude, lon: c.centreLongitude);
  }
}

/// The list to show for what the phone answered: the near places first, then
/// one or two far ones that are called exactly so (somebody in Delhi may mean
/// a dog in Goa). With nothing near, only far ones.
FoundPlaces foundPlacesOf(List<Map<Object?, Object?>> hits,
    {required String text, ({double lat, double lon})? near}) {
  final all = <FoundPlace>[];
  for (final h in hits) {
    final place = _placeOf(h.cast<String, Object?>(), near);
    if (place == null) continue;
    final twice = all.any((o) =>
        sameName(o.name, place.name) && placeMetres(o.at, place.at) < 300);
    if (!twice) all.add(place);
  }
  if (near == null) return (places: all, nothingNear: false);
  final close = [
    for (final p in all)
      if (p.metres! <= kNearMetres) p,
  ];
  if (close.isEmpty) return (places: all, nothingNear: all.isNotEmpty);
  return (
    places: [
      ...close,
      ...all
          .where((p) => p.metres! > kNearMetres && sameName(p.name, text))
          .take(2),
    ],
    nothingNear: false,
  );
}

FoundPlace? _placeOf(Map<String, Object?> h, ({double lat, double lon})? near) {
  final lat = h['lat'], lon = h['lon'];
  var name = (h['name'] as String?)?.trim() ?? '';
  if (lat is! double || lon is! double) return null;
  // Never a house number in a dog's place, also when somebody searched for it.
  final number = (h['number'] as String?)?.trim() ?? '';
  String street(String s) => number.isNotEmpty && s.startsWith('$number ')
      ? s.substring(number.length).trim()
      : s;
  name = street(name);
  if (name.isEmpty) return null;
  final parts = placeNameOfParts(h);
  final at = (lat: lat, lon: lon);
  final where = <String>[];
  for (var p in ((h['address'] as String?) ?? '').split(',')) {
    // "Delhi 110001"
    p = street(p.trim().replaceFirst(RegExp(r'\s*\b\d{3}\s?\d{3}$'), '').trim());
    if (p.isEmpty || p == 'India' || p == number || sameName(p, name)) continue;
    if (!where.any((w) => sameName(w, p))) where.add(p);
  }
  return FoundPlace(
    name: name,
    address: where.length <= 3
        ? where.join(', ')
        : [where.first, ...where.sublist(where.length - 2)].join(', '),
    at: at,
    words: (
      spot: clampRunes(name, kMaxPlaceLength),
      district: parts?.district ?? '',
      city: parts?.city ?? '',
    ),
    metres: near == null ? null : placeMetres(near, at),
  );
}

/// Overridden in tests with a fake.
final placeSearchProvider =
    Provider<PlaceSearch>((ref) => const PhonePlaceSearch());
