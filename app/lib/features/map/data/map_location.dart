import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Whether the map may show where you are.
enum MapAccess { granted, denied, deniedForever, serviceOff }

/// The map's view of the device location ([ADR-0023] § 7). What it reads only
/// centres the map and draws your dot. It is never stored, sent or logged.
abstract class MapLocation {
  /// The current access. With [ask], a person who hasn't answered yet is asked
  /// now; the map calls this with `ask: true` when it is first opened, never at
  /// launch.
  Future<MapAccess> access({required bool ask});

  /// Roughly where the phone is, to start the map there; null if no fix comes.
  Future<({double lat, double lon})?> roughPosition();
}

class GeolocatorMapLocation implements MapLocation {
  const GeolocatorMapLocation();

  static const _timeout = Duration(seconds: 8);

  @override
  Future<MapAccess> access({required bool ask}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return MapAccess.serviceOff;
      }
      var permission = await Geolocator.checkPermission();
      if (ask && permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      return switch (permission) {
        LocationPermission.always ||
        LocationPermission.whileInUse =>
          MapAccess.granted,
        LocationPermission.deniedForever => MapAccess.deniedForever,
        _ => MapAccess.denied,
      };
    } catch (_) {
      return MapAccess.denied;
    }
  }

  @override
  Future<({double lat, double lon})?> roughPosition() async {
    try {
      final last = await Geolocator.getLastKnownPosition();
      final p = last ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: _timeout,
            ),
          ).timeout(_timeout);
      return (lat: p.latitude, lon: p.longitude);
    } catch (_) {
      return null;
    }
  }
}

/// Overridden in tests with a fake.
final mapLocationProvider = Provider<MapLocation>(
  (ref) => const GeolocatorMapLocation(),
);
