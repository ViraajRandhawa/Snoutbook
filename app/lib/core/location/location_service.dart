import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'scan_place.dart';

/// Where the phone is, for a scan (F-011 / [ADR-0008], ADR-0038).
///
/// The service only ever gets the ~4.9 km cell. The position itself stays on
/// the phone, where it ranks the dogs to pick from.
///
/// **Every path through this class can return null, and null is normal.**
/// Permission denied, location services off, a device that never gets a fix, a
/// timeout — all produce null and the feature simply doesn't contribute. Nothing
/// here may ever block a registration or a scan: location is an accelerant, and a
/// person standing in a basement with location off must still be able to register
/// the dog in front of them.
abstract class LocationService {
  /// Where the phone is now, as well as it can tell in a few seconds, or null.
  Future<ScanPlace?> currentPlace();
}

class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  /// Bounded so a device that never resolves a fix costs a few seconds, not a
  /// hung scan. A dropped geo signal is invisible to the user; a frozen scan
  /// button is not.
  static const _timeout = Duration(seconds: 6);

  /// A fix from before the dog came into view is still about here.
  static const _recent = Duration(minutes: 2);

  /// iOS shows its precise-location prompt each time it is asked: once a run.
  static bool _askedPrecise = false;

  @override
  Future<ScanPlace?> currentPlace() async {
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

      // iOS with Precise Location off gives a fix kilometres wide, so every
      // scan asked for the spot on a map (M16). Ask iOS, once a run, for
      // precise location this time (Info.plist `ScanPlace`); a no stands.
      if (defaultTargetPlatform == TargetPlatform.iOS && !_askedPrecise) {
        _askedPrecise = true; // before any wait: two scans ask once
        try {
          if (await Geolocator.getLocationAccuracy() ==
              LocationAccuracyStatus.reduced) {
            await Geolocator.requestTemporaryFullAccuracy(
                purposeKey: 'ScanPlace');
          }
        } catch (_) {
          // Optional, like everything here.
        }
      }

      // `high`: the dogs are ranked by how near their pins are, street by
      // street. Indoors that may not come in time; a recent fix is the next
      // best thing.
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: _timeout,
          ),
        ).timeout(_timeout);
      } catch (_) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null &&
            DateTime.now().difference(last.timestamp) <= _recent) {
          position = last;
        }
      }
      if (position == null) return null;
      return ScanPlace(
        lat: position.latitude,
        lon: position.longitude,
        accuracyMetres: position.accuracy,
        fromPhone: true,
      );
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
