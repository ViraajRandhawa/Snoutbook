import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/location/geohash.dart';
import '../../../data/map/map_pin.dart';

/// Whether the map may show where you are.
enum MapAccess { granted, denied, deniedForever, serviceOff }

/// Why a dog couldn't be put on the map just now.
enum PinProblem {
  /// Location services are off on the phone.
  off,

  /// Snoutbook may not use location.
  denied,

  /// Precise location is off for Snoutbook (iOS "Precise: Off", Android
  /// "Approximate"): the fix is kilometres wide, so a street cell from it
  /// would be a wrong pin.
  approximate,

  /// A fix came, but not a close enough one, or none came in time.
  vague,
}

/// Where to put a dog on the map: its kind's cell, or why there isn't one.
class PinFix {
  const PinFix.cell(String this.cell) : problem = null;
  const PinFix.problem(PinProblem this.problem) : cell = null;

  final String? cell;
  final PinProblem? problem;
}

/// What each [PinProblem] says, after "We couldn't put {name} on the map."
String pinProblemText(PinProblem p) => switch (p) {
      PinProblem.off => 'Location is off on this phone.',
      PinProblem.denied =>
        'Snoutbook can’t use your location. You can allow it in Settings.',
      PinProblem.approximate =>
        'Precise location is off for Snoutbook, so we can’t tell which street '
            'you’re on. You can turn it on in Settings.',
      PinProblem.vague =>
        'We couldn’t get a close enough fix. Try again outdoors.',
    };

/// The map's view of the device location ([ADR-0023] § 7). For the map it only
/// centres the view and draws your dot, and is never stored, sent or logged.
/// For a pin it is reduced to the dog's cell on the phone; only the cell is
/// ever written.
abstract class MapLocation {
  /// The current access. With [ask], a person who hasn't answered yet is asked
  /// now; the map calls this with `ask: true` when it is first opened, never at
  /// launch.
  Future<MapAccess> access({required bool ask});

  /// Roughly where the phone is, to start the map there; null if no fix comes.
  Future<({double lat, double lon})?> roughPosition();

  /// The cell to put a dog of [kind] at, from where the phone is now, or why
  /// not. A street pin needs a fix within ~100 m, a pet's within ~600 m
  /// (ADR-0023 trade-offs): a vaguer fix would put the pin in the wrong cell.
  Future<PinFix> pinCell(DogKind kind);
}

class GeolocatorMapLocation implements MapLocation {
  const GeolocatorMapLocation();

  static const _timeout = Duration(seconds: 8);
  static const _pinTimeout = Duration(seconds: 12);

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

  @override
  Future<PinFix> pinCell(DogKind kind) async {
    final street = kind == DogKind.street;
    switch (await access(ask: true)) {
      case MapAccess.serviceOff:
        return const PinFix.problem(PinProblem.off);
      case MapAccess.denied || MapAccess.deniedForever:
        return const PinFix.problem(PinProblem.denied);
      case MapAccess.granted:
        break;
    }
    try {
      final reduced = await Geolocator.getLocationAccuracy() ==
          LocationAccuracyStatus.reduced;
      if (reduced && street) return const PinFix.problem(PinProblem.approximate);
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: street ? LocationAccuracy.best : LocationAccuracy.medium,
          timeLimit: _pinTimeout,
        ),
      ).timeout(_pinTimeout);
      if (p.accuracy > (street ? 100 : 600)) {
        return PinFix.problem(
            reduced ? PinProblem.approximate : PinProblem.vague);
      }
      return PinFix.cell(encodeGeohash(p.latitude, p.longitude,
          precision: kind.pinPrecision));
    } catch (_) {
      return const PinFix.problem(PinProblem.vague);
    }
  }
}

/// Overridden in tests with a fake.
final mapLocationProvider = Provider<MapLocation>(
  (ref) => const GeolocatorMapLocation(),
);
