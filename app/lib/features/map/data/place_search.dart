import 'package:flutter/foundation.dart';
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
    this.city = '',
    this.metres,
  });

  /// "Khan Market".
  final String name;

  /// Where that is, without the name, the post code and the country: "Rabindra
  /// Nagar, New Delhi". It tells two places of one name apart.
  final String address;

  /// The town, '' when the phone knows none.
  final String city;

  final ({double lat, double lon}) at;

  /// How far it is from where the map was; null when the map showed no
  /// particular place.
  final double? metres;

  /// Whether it is in [town], as somebody types it ("Delhi" for New Delhi).
  bool isIn(String town) =>
      sameName(city, town) ||
      address.split(',').any((part) => sameName(part, town));
}

/// [places] in the order to show. [nothingNear]: there was a place to search
/// around, and all of these are far from it.
typedef FoundPlaces = ({List<FoundPlace> places, bool nothingNear});

/// Finds a place somebody types ("Khan Market") with the phone's own map
/// service: free, no key, and nothing of ours is stored. The text goes to
/// Apple or Google as any Maps search would, with the area the map shows, to
/// about 5 km ([PhonePlaceSearch]).
abstract class PlaceSearch {
  /// The places called like [text], those around [near] first, [most] at the
  /// most. Empty when there are none; throws when the search failed.
  Future<FoundPlaces> find(String text,
      {({double lat, double lon})? near, int most = 6});
}

/// Further than this from the middle of the map is not near: a big city from
/// one side to the other.
const kNearMetres = 40000.0;

/// With something near, a place of the same name on another continent is only
/// in the way: India is about 3,200 km long.
const _farMetres = 3500000.0;

class PhonePlaceSearch implements PlaceSearch {
  const PhonePlaceSearch();

  static const _timeout = Duration(seconds: 10);

  /// With no place to search around: Snoutbook's dogs are in India, and
  /// "Salem" is also in Oregon.
  static const _india = (lat: 22.5, lon: 79.0);
  static const _indiaMetres = 3400000.0;

  @override
  Future<FoundPlaces> find(String text,
      {({double lat, double lon})? near, int most = 6}) async {
    final q = text.trim();
    if (q.isEmpty) return (places: const <FoundPlace>[], nothingNear: false);
    final around = near == null ? _india : _roughly(near);
    final hits = await PhonePlaceNamer.channel
        .invokeListMethod<Map<Object?, Object?>>('findPlaces', {
      'text': q,
      'lat': around.lat,
      'lon': around.lon,
      'metres': near == null ? _indiaMetres : 2 * kNearMetres,
      'most': most,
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
/// a dog in Goa). With nothing near, only far ones. "Indiranagar, Bengaluru"
/// names its town: the one there comes first, however far.
FoundPlaces foundPlacesOf(List<Map<Object?, Object?>> hits,
    {required String text, ({double lat, double lon})? near}) {
  final comma = text.indexOf(',');
  final name = comma < 0 ? text : text.substring(0, comma);
  final town = comma < 0 ? '' : text.substring(comma + 1).trim();
  final all = <FoundPlace>[];
  for (final h in hits) {
    final place = _placeOf(h.cast<String, Object?>(), near);
    if (place == null) continue;
    // The phone's guess, when it had nothing called so: only a typing mistake.
    if (h['guess'] == true && !_mistyped(name, place.name)) continue;
    final twice = all.any((o) =>
        sameName(o.name, place.name) && placeMetres(o.at, place.at) < 300);
    if (!twice) all.add(place);
  }
  bool called(FoundPlace p) => sameName(p.name, name);
  final there = [
    if (town.isNotEmpty)
      for (final p in all)
        if (called(p) && p.isIn(town)) p,
  ];
  final rest = [
    for (final p in all)
      if (!there.contains(p)) p,
  ];
  if (near == null) return (places: [...there, ...rest], nothingNear: false);
  final close = [
    for (final p in rest)
      if (p.metres! <= kNearMetres) p,
  ];
  if (there.isEmpty && close.isEmpty) {
    return (places: rest, nothingNear: rest.isNotEmpty);
  }
  return (
    places: [
      ...there,
      ...close,
      ...rest
          .where((p) =>
              p.metres! > kNearMetres && p.metres! < _farMetres && called(p))
          .take(2),
    ],
    nothingNear: false,
  );
}

/// Whether [typed] is [name], or its start, with at most one wrong letter in
/// each long word: "Mandi hose" for "Mandi House Circle".
bool _mistyped(String typed, String name) {
  List<String> words(String s) => s
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
      .where((w) => w.isNotEmpty)
      .toList();
  final known = words(name);
  final asked = words(typed);
  return asked.isNotEmpty &&
      asked.every((w) =>
          known.any((k) => k == w || w.length >= 4 && _oneLetterOff(w, k)));
}

/// One letter wrong, missing or too many, or two next to each other swapped.
bool _oneLetterOff(String a, String b) {
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  String from(String s, int n) => n < s.length ? s.substring(n) : '';
  if (a.length == b.length) {
    return from(a, i + 1) == from(b, i + 1) ||
        i + 1 < a.length &&
            a[i] == b[i + 1] &&
            a[i + 1] == b[i] &&
            from(a, i + 2) == from(b, i + 2);
  }
  return a.length == b.length + 1 && from(a, i + 1) == from(b, i) ||
      b.length == a.length + 1 && from(b, i + 1) == from(a, i);
}

/// "12", "B-12", "8-2-603/23": a house number and nothing else.
final _houseNumber = RegExp(r'^([a-z]{1,2}-|[a-z])?\d[\w/-]*$', caseSensitive: false);

/// "12 & 13", "Ground Floor", "Shop 2", "No 1/373", "L 112": where in a
/// building something is.
final _unit = RegExp(
    r'^(\d+( ?[&,/-] ?\d+)+|[\w-]+ floor|(shop|flat|plot|unit|no|[a-z])\b\.? ?(no\b\.? ?)?\d[\w/-]*)$',
    caseSensitive: false);

/// The same before a name: "B-12 Rose Villa", "8-2-603/23, MG Road". Not "100
/// Feet Road" or "5th Block", which are called so.
final _numbered = RegExp(r'^([a-z]{1,2}-\d\w*|\d+[/-][\w/-]+)[,\s]+',
    caseSensitive: false);

/// Google's code for a point with no address: "7JVW+HG".
final _plusCode = RegExp(r'^[2-9CFGHJMPQRVWX]{4,8}\+[2-9CFGHJMPQRVWX]{2,3}\b');

FoundPlace? _placeOf(Map<String, Object?> h, ({double lat, double lon})? near) {
  final lat = h['lat'], lon = h['lon'];
  if (lat is! double || lon is! double) return null;
  // Never a house number in a dog's place, also when somebody searched for it.
  final number = (h['number'] as String?)?.trim() ?? '';
  String plain(Object? words) {
    var s = (words as String?)?.trim() ?? '';
    if (number.isNotEmpty && s.startsWith(RegExp('${RegExp.escape(number)}[,\\s]'))) {
      s = s.substring(number.length).replaceFirst(RegExp(r'^[,\s]+'), '');
    }
    s = s.replaceFirst(_numbered, '');
    return s == number ||
            _houseNumber.hasMatch(s) ||
            _unit.hasMatch(s) ||
            _plusCode.hasMatch(s) ||
            sameName(s, 'Unnamed Road')
        ? ''
        : s;
  }

  final city = plain(h['locality']);
  final name = [h['name'], h['street'], h['subLocality'], city]
      .map(plain)
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  if (name.isEmpty) return null;
  final at = (lat: lat, lon: lon);
  final where = <String>[];
  for (final part in ((h['address'] as String?) ?? '').split(',')) {
    // "Delhi 110001"
    final p = plain(part.trim().replaceFirst(RegExp(r'\s*\b\d{3}\s?\d{3}$'), ''));
    if (p.isEmpty || p == 'India' || sameName(p, name)) continue;
    if (!where.any((w) => sameName(w, p))) where.add(p);
  }
  return FoundPlace(
    name: clampRunes(name, kMaxPlaceLength),
    address: where.length <= 3
        ? where.join(', ')
        : [where.first, ...where.sublist(where.length - 2)].join(', '),
    at: at,
    city: city,
    metres: near == null ? null : placeMetres(near, at),
  );
}

/// What a dog's place is called when [place] was chosen for it: [named] is what
/// the phone calls that point. A pet, or a dog off the map, gets the
/// neighbourhood from there and never the building that was searched for. With
/// no [named], only the town is safe for them.
PlaceName nameOfChosen(FoundPlace place, PlaceName? named) => (
      // A phone in Hindi searches in Hindi, but everybody reads these words.
      spot: named != null && !RegExp('[A-Za-z]').hasMatch(place.name)
          ? named.spot
          : place.name,
      district: named?.district ?? '',
      city: named?.city ?? place.city,
    );

/// Overridden in tests with a fake.
final placeSearchProvider =
    Provider<PlaceSearch>((ref) => const PhonePlaceSearch());
