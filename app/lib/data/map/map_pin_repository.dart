import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog_repository.dart' show firestoreProvider;
import 'map_pin.dart';

/// Reads `mapPins` for the map ([ADR-0023]). Placing and removing pins is the
/// dog repository's job, in the same batch as the dog.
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
}

/// Overridden in tests with a fake, like every other repository provider.
final mapPinRepositoryProvider = Provider<MapPinRepository>(
  (ref) => MapPinRepository(ref.watch(firestoreProvider)),
);
