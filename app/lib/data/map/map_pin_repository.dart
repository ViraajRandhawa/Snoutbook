import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/images/image_pipeline.dart';
import '../ai_client/ai_client.dart' show aiClientProvider;
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show HomePlace, firestoreProvider;
import 'map_pin.dart';
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_map_pin_repository.dart';

/// Reads `mapPins` for the map, and places or removes one dog's pin on its own
/// ([ADR-0023]). A pin that has to change with the dog (registration, a new
/// name or kind) is written by the dog repository, in the dog's batch.
class MapPinRepository {
  MapPinRepository(this._db);

  final FirebaseFirestore _db;

  /// `firestore.rules` refuses a pin query without a limit of at most 200.
  static const queryLimit = 200;

  /// Every pin whose cell starts with [prefix]: a range query on `cell`, which
  /// the automatic single-field index serves. `{` sorts just after `z`, the
  /// last geohash character.
  Future<List<MapPin>> pinsIn(String prefix) async {
    final snap = await _db
        .collection('mapPins')
        .where('cell', isGreaterThanOrEqualTo: prefix)
        .where('cell', isLessThan: '$prefix{')
        .limit(queryLimit)
        .get();
    // Offline, an empty cache answers instead of failing: that is "couldn't
    // load", not "no dogs here".
    if (snap.metadata.isFromCache && snap.docs.isEmpty) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return [
      for (final doc in snap.docs) ?MapPin.fromMap(doc.id, doc.data()),
    ];
  }

  /// Every pin in [prefix] however many there are, for ranking a scan's dogs:
  /// [pinsIn] stops at [queryLimit], and the one cut could be the dog here.
  Future<List<MapPin>> allPinsIn(String prefix) async {
    final pins = <MapPin>[];
    DocumentSnapshot<Map<String, dynamic>>? after;
    for (var page = 0; page < 5; page++) {
      var query = _db
          .collection('mapPins')
          .where('cell', isGreaterThanOrEqualTo: prefix)
          .where('cell', isLessThan: '$prefix{')
          .orderBy('cell')
          .limit(queryLimit);
      if (after != null) query = query.startAfterDocument(after);
      // Not the offline cache: it answers with an empty list, and "no pins"
      // would read as "no dogs here".
      final snap = await query.get(const GetOptions(source: Source.server));
      for (final doc in snap.docs) {
        final pin = MapPin.fromMap(doc.id, doc.data());
        if (pin != null) pins.add(pin);
      }
      if (snap.docs.length < queryLimit) break;
      after = snap.docs.last;
    }
    return pins;
  }

  /// The dog's pin as it changes, or null while it has none: what the
  /// "Show on the map" switch shows.
  Stream<MapPin?> watchPin(String dogId) => _db
      .collection('mapPins')
      .doc(dogId)
      .snapshots()
      .map((doc) => doc.exists ? MapPin.fromMap(doc.id, doc.data()!) : null);

  /// Puts [dog] on the map at [place]: where its person says it lives, from
  /// the location picker (round 3), never wherever the phone is. The dog's
  /// ~5 km area and how the place was set go in the same batch, so the
  /// profile and the pin agree. [areaLabel] and [city], when given, replace
  /// the dog's area words ('' removes them). The thumbnail is made fresh from
  /// the dog's hero photo.
  Future<void> place(Dog dog, HomePlace place,
      {String? areaLabel, String? city}) {
    final kind = dog.kind;
    if (kind == null) throw StateError('A dog needs a kind to go on the map.');
    if (place.cell.length != kind.pinPrecision) {
      throw ArgumentError.value(place.cell, 'place',
          'a ${kind.name} pin is a geohash-${kind.pinPrecision} cell');
    }
    final batch = _db.batch()
      ..set(
          _db.collection('mapPins').doc(dog.id),
          newPinFields(
            cell: place.cell,
            kind: kind,
            name: dog.name,
            thumb: mapThumbFromHero(dog.photoBase64),
          ))
      ..update(_db.collection('dogs').doc(dog.id), {
        ...place.dogFields(),
        // Rules require the server stamp on every dog update.
        'updatedAt': FieldValue.serverTimestamp(),
        if (areaLabel != null)
          'areaLabel': areaLabel.isEmpty ? FieldValue.delete() : areaLabel,
        if (city != null) 'city': city.isEmpty ? FieldValue.delete() : city,
      });
    return batch.commit();
  }

  /// Takes the dog off the map at once.
  Future<void> remove(String dogId) =>
      _db.collection('mapPins').doc(dogId).delete();

  /// Other words for the dog's place, and nothing else ('' for none).
  Future<void> setWords(String dogId,
          {required String areaLabel, required String city}) =>
      _db.collection('dogs').doc(dogId).update({
        'areaLabel': areaLabel.isEmpty ? FieldValue.delete() : areaLabel,
        'city': city.isEmpty ? FieldValue.delete() : city,
        'updatedAt': FieldValue.serverTimestamp(),
      });
}

/// The 96 px pin thumbnail from a dog's base64 hero, or null.
String? mapThumbFromHero(String? photoBase64) {
  if (photoBase64 == null || photoBase64.isEmpty) return null;
  try {
    final thumb = makeMapThumb(base64Decode(photoBase64));
    return thumb == null ? null : base64Encode(thumb);
  } on FormatException {
    return null;
  }
}

/// Overridden in tests with a fake, like every other repository provider.
final mapPinRepositoryProvider = Provider<MapPinRepository>(
  (ref) => kSupabase
      ? SupabaseMapPinRepository(
          ref.watch(supabaseClientProvider), ref.watch(aiClientProvider))
      : MapPinRepository(ref.watch(firestoreProvider)),
);

/// One dog's pin, live (the profile's map switch).
final dogPinProvider = StreamProvider.autoDispose.family<MapPin?, String>(
  (ref, dogId) => ref.watch(mapPinRepositoryProvider).watchPin(dogId),
);
