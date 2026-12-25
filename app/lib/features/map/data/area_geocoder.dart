import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';

/// Turns a typed area ("Indiranagar, Bengaluru") into a point, using the
/// phone's own geocoder (Apple's CLGeocoder on iOS, Android's Geocoder). It is
/// free and needs no key; the text goes to Apple or Google as any Maps search
/// would, and nothing of ours is stored. The point it returns stays on the
/// phone: callers keep only the coarse cell (ADR-0026).
abstract class AreaGeocoder {
  /// The best match for [area], or null if there is none. Throws when the
  /// lookup failed, which on an iPhone "no such place" also is: Apple's
  /// geocoder gives one error for both.
  Future<({double lat, double lon})?> find(String area);
}

class PhoneGeocoder implements AreaGeocoder {
  PhoneGeocoder({
    @visibleForTesting Future<List<Location>> Function(String query)? lookup,
  }) : _lookup = lookup ?? Geocoding().locationFromAddress;

  final Future<List<Location>> Function(String query) _lookup;

  static const _timeout = Duration(seconds: 8);

  @override
  Future<({double lat, double lon})?> find(String area) async {
    final q = area.trim();
    if (q.isEmpty) return null;
    // Snoutbook's dogs are in India; a bare locality ("Koramangala") is often
    // ambiguous worldwide, so it is tried with the country only if the plain
    // text finds nothing.
    Object? failure;
    for (final query in [q, if (!q.toLowerCase().contains('india')) '$q, India']) {
      try {
        final hits = await _lookup(query).timeout(_timeout);
        if (hits.isNotEmpty) {
          return (lat: hits.first.latitude, lon: hits.first.longitude);
        }
        failure = null;
      } on TimeoutException {
        // No signal: Android 13 and later never answer. The next form would
        // only wait as long again.
        rethrow;
      } on Object catch (e) {
        failure = e;
      }
    }
    if (failure != null) throw failure;
    return null;
  }
}

/// Overridden in tests with a fake.
final areaGeocoderProvider = Provider<AreaGeocoder>((ref) => PhoneGeocoder());
