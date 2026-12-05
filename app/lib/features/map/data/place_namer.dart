import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';

/// A place's name as people say it: the neighbourhood and the town.
typedef PlaceName = ({String area, String city});

/// Names a point ("Lajpat Nagar", "Delhi") with the phone's own geocoder
/// (Apple's CLGeocoder, Android's Geocoder), like [AreaGeocoder] in reverse:
/// free, no key, and nothing of ours is stored. The point goes to Apple or
/// Google as any Maps lookup would, and stays on the phone otherwise
/// (ADR-0047). Used for the location row's words and the conflict question.
abstract class PlaceNamer {
  /// The name of the place at [lat]/[lon], or null when there is none or
  /// the lookup failed.
  Future<PlaceName?> nameOf(double lat, double lon);
}

class PhonePlaceNamer implements PlaceNamer {
  PhonePlaceNamer();

  Geocoding? _geocoding;

  static const _timeout = Duration(seconds: 8);

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async {
    try {
      final marks = await (_geocoding ??= Geocoding())
          .placemarkFromCoordinates(lat, lon)
          .timeout(_timeout);
      for (final m in marks) {
        final name = placeNameOf(
          subLocality: m.subLocality,
          locality: m.locality,
          subAdministrativeArea: m.subAdministrativeArea,
          administrativeArea: m.administrativeArea,
        );
        if (name != null) return name;
      }
    } catch (_) {
      // Offline, rate-limited or nothing there: the row asks instead.
    }
    return null;
  }
}

/// The area and city from a placemark's parts: the neighbourhood when there
/// is one, the town, else the district or state (an island has no town).
/// Null when there is nothing to call it.
PlaceName? placeNameOf({
  String? subLocality,
  String? locality,
  String? subAdministrativeArea,
  String? administrativeArea,
}) {
  String? clean(String? s) {
    final t = s?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  final city = clean(locality) ??
      clean(subAdministrativeArea) ??
      clean(administrativeArea);
  final area = clean(subLocality);
  if (city == null && area == null) return null;
  if (area == null || area == city) return (area: city!, city: '');
  return (area: area, city: city ?? '');
}

/// Overridden in tests with a fake.
final placeNamerProvider = Provider<PlaceNamer>((ref) => PhonePlaceNamer());
