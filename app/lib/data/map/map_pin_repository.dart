import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/images/image_pipeline.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import 'map_pin.dart';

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
    return [
      for (final doc in snap.docs) ?MapPin.fromMap(doc.id, doc.data()),
    ];
  }

  /// The dog's pin as it changes, or null while it has none: what the
  /// "Show on the map" switch shows.
  Stream<MapPin?> watchPin(String dogId) => _db
      .collection('mapPins')
      .doc(dogId)
      .snapshots()
      .map((doc) => doc.exists ? MapPin.fromMap(doc.id, doc.data()!) : null);

  /// Puts [dog] on the map at [cell], now: a new pin, or "seen here today" for
  /// one that exists. The thumbnail is made fresh from the dog's hero photo.
  Future<void> place(Dog dog, String cell, {DateTime? now}) {
    final kind = dog.kind;
    if (kind == null) throw StateError('A dog needs a kind to go on the map.');
    return _db.collection('mapPins').doc(dog.id).set(newPinFields(
          cell: cell,
          kind: kind,
          name: dog.name,
          now: now ?? DateTime.now(),
          thumb: mapThumbFromHero(dog.photoBase64),
        ));
  }

  /// Takes the dog off the map at once.
  Future<void> remove(String dogId) =>
      _db.collection('mapPins').doc(dogId).delete();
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
  (ref) => MapPinRepository(ref.watch(firestoreProvider)),
);

/// One dog's pin, live (the profile's map switch).
final dogPinProvider = StreamProvider.autoDispose.family<MapPin?, String>(
  (ref, dogId) => ref.watch(mapPinRepositoryProvider).watchPin(dogId),
);
