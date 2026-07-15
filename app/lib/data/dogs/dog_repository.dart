import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dog.dart';

/// Fields captured by the registration wizard. A small value object so the
/// controller doesn't pass a long argument list into the repository.
class DogDraft {
  const DogDraft({
    required this.name,
    required this.sex,
    required this.ageBand,
    required this.earNotch,
    this.areaLabel,
    this.notes,
    this.photoBase64,
  });

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String? areaLabel;
  final String? notes;
  final String? photoBase64;
}

/// The app's view of dog storage. Presentation/application depend only on this
/// interface, so the whole flow is exercisable without Firebase (ADR-0016) —
/// exactly as `AuthRepository` is.
abstract class DogRepository {
  /// All active dogs, newest first.
  Stream<List<Dog>> watchDogs();

  /// Registers a new dog and returns its id.
  Future<String> registerDog(DogDraft draft, {required String registeredBy});

  Future<Dog?> getDog(String id);
}

/// The real repository — the only layer that talks to Firestore for dogs. Returns
/// domain [Dog]s, never `DocumentSnapshot`s (frontend.md). AI-written
/// `breedEstimate`/embeddings are out of scope for the beta.
class FirestoreDogRepository implements DogRepository {
  FirestoreDogRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _dogs => _db.collection('dogs');

  @override
  Stream<List<Dog>> watchDogs() {
    return _dogs
        .where('status', isEqualTo: 'active')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(Dog.fromDoc).toList());
  }

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
  }) async {
    final ref = await _dogs.add({
      'name': draft.name,
      'sex': draft.sex,
      'ageBand': draft.ageBand,
      'earNotch': draft.earNotch,
      'status': 'active',
      if (draft.areaLabel != null && draft.areaLabel!.isNotEmpty)
        'areaLabel': draft.areaLabel,
      if (draft.notes != null && draft.notes!.isNotEmpty) 'notes': draft.notes,
      if (draft.photoBase64 != null) 'photoBase64': draft.photoBase64,
      'registeredBy': registeredBy,
      // Server timestamp so ordering is authoritative regardless of device clocks.
      'createdAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  @override
  Future<Dog?> getDog(String id) async {
    final doc = await _dogs.doc(id).get();
    return doc.exists ? Dog.fromDoc(doc) : null;
  }
}

/// Firestore handle. Overridable in tests.
final firestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

/// Overridden in `main()` (and tests) — the real repo in the app, a fake in
/// widget tests, just like `authRepositoryProvider`.
final dogRepositoryProvider = Provider<DogRepository>(
  (ref) => FirestoreDogRepository(ref.watch(firestoreProvider)),
);

/// The live community of registered dogs. UI consumes the `AsyncValue` so
/// loading/error states are handled by construction (ADR-0016).
final dogsProvider = StreamProvider<List<Dog>>(
  (ref) => ref.watch(dogRepositoryProvider).watchDogs(),
);
