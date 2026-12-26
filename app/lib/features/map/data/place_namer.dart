import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';

import '../../../data/map/map_pin.dart';

/// A place's name as people say it. `area` is the spot ("Mandi House",
/// "Babar Road, Connaught Place"), `district` only the neighbourhood
/// ("Connaught Place"), `city` the town, or '' when there is none to add.
typedef PlaceName = ({String area, String district, String city});

extension PlaceWordsFor on PlaceName {
  /// The words for a dog of this [kind]. A street dog's name the spot. A pet
  /// may live in somebody's home, so its words stop at the district.
  String areaFor(DogKind? kind) => kind == DogKind.pet ? district : area;
}

/// Names a point ("Mandi House", "New Delhi") with the phone's own geocoder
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

  /// ios/Runner/Places.swift: the geocoding package leaves out the landmarks.
  @visibleForTesting
  static const channel = MethodChannel('snoutbook/places');

  Geocoding? _geocoding;

  static const _timeout = Duration(seconds: 8);

  @override
  Future<PlaceName?> nameOf(double lat, double lon) async {
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        final parts = await channel.invokeMapMethod<String, Object?>(
            'placeParts', {'lat': lat, 'lon': lon}).timeout(_timeout);
        return parts == null ? null : placeNameOfParts(parts);
      }
      // In English on every phone, as on the iPhone: everybody reads the
      // words this phone saves.
      final marks = await (_geocoding ??=
              Geocoding(locale: const Locale('en', 'IN')))
          .placemarkFromCoordinates(lat, lon)
          .timeout(_timeout);
      for (final m in marks) {
        final name = placeNameOf(
          street: m.thoroughfare,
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

/// [placeNameOf] for what ios/Runner/Places.swift answers.
PlaceName? placeNameOfParts(Map<String, Object?> parts) => placeNameOf(
      landmarks: [
        for (final l in parts['landmarks'] as List? ?? const [])
          if (l is String) l,
      ],
      street: parts['street'] as String?,
      subLocality: parts['subLocality'] as String?,
      locality: parts['locality'] as String?,
      subAdministrativeArea: parts['subAdministrativeArea'] as String?,
      administrativeArea: parts['administrativeArea'] as String?,
    );

/// Overridden in tests with a fake.
final placeNamerProvider = Provider<PlaceNamer>((ref) => PhonePlaceNamer());
