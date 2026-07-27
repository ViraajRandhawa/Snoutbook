import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'geohash.dart';

/// Coarse-location capability (F-011 / [ADR-0008]).
///
/// Two callers, one shape: registration records roughly where a dog lives, and a
/// scan says roughly where the scanner is standing. The service compares the two
/// to help split visually similar dogs across neighbourhoods.
///
/// **Every path through this class can return null, and null is normal.**
/// Permission denied, location services off, a device that never gets a fix, a
/// timeout — all produce null and the feature simply doesn't contribute. Nothing
/// here may ever block a registration or a scan: location is an accelerant, and a
/// person standing in a basement with location off must still be able to register
/// the dog in front of them.
abstract class LocationService {
  /// The caller's approximate location as a precision-5 geohash, or null.
  Future<String?> currentGeohash();
}

class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  /// Bounded so a device that never resolves a fix costs a few seconds, not a
  /// hung scan. A dropped geo signal is invisible to the user; a frozen scan
  /// button is not.
  static const _timeout = Duration(seconds: 6);

  @override
  Future<String?> currentGeohash() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      // `low` accuracy on purpose: the result is rounded to a ~4.9 km cell
      // anyway, so asking the OS for a precise fix would spend battery and
      // acquire a precision we are contractually about to throw away.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: _timeout,
        ),
      ).timeout(_timeout);

      return encodeGeohash(position.latitude, position.longitude);
    } catch (_) {
      // Plugin errors, platform exceptions, timeouts — location is optional, so
      // every failure degrades to "no signal" rather than surfacing to the user.
      return null;
    }
  }
}

/// Overridden in tests with a fake, like every other repository provider.
final locationServiceProvider = Provider<LocationService>(
  (ref) => const GeolocatorLocationService(),
);
