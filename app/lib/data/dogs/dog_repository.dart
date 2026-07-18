import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dog.dart';

/// The editable identity fields (S-07c details / S-08 edit mode) — everything a
/// registrant types or picks, with no images attached.
class DogDetails {
  const DogDetails({
    required this.name,
    this.sex = 'unknown',
    this.ageBand = 'adult',
    this.earNotch = 'unsure',
    this.collar = 'unsure',
    this.temperamentTags = const [],
    this.notes,
    this.areaLabel,
  });

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String? notes;
  final String? areaLabel;
}

/// Everything the registration wizard captured (F-003): details + normalized
/// photo bytes. Held in memory until confirm — abandoning the wizard discards
/// it with zero public artifacts (AC2).
class DogDraft {
  const DogDraft({
    required this.details,
    this.bodyPhotos = const [],
    this.nosePhotos = const [],
  });

  final DogDetails details;
  final List<Uint8List> bodyPhotos;
  final List<Uint8List> nosePhotos;

  String get nosePrintStatus => nosePhotos.isEmpty ? 'skipped' : 'captured';
}

/// The app's view of dog storage. Presentation/application depend only on this
/// interface, so the whole flow is exercisable without Firebase (ADR-0016) —
/// exactly as `AuthRepository` is.
abstract class DogRepository {
  /// All active dogs, newest first.
  Stream<List<Dog>> watchDogs();

  /// Registers a new dog **atomically** — the dog doc and every photo doc land
  /// in one batch, so a failure publishes nothing (F003-T5 / AC2).
  Future<String> registerDog(DogDraft draft, {required String registeredBy});

  Future<Dog?> getDog(String id);

  /// The dog's photo docs, oldest first (registration order).
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId);

  /// Registrant edit (F-006): rewrites the identity fields.
  Future<void> updateDetails(String dogId, DogDetails details);

  /// Adds body photos from the profile's edit mode (F-006 / F-004).
  Future<void> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy});

  /// Nose re-capture from the profile (F-005 T4): stores the shots and flips
  /// `nosePrintStatus` to `captured` in one batch.
  Future<void> addNosePhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy});
}

/// The real repository — the only layer that talks to Firestore for dogs.
/// Returns domain [Dog]s, never `DocumentSnapshot`s (frontend.md). AI-written
/// `breedEstimate`/embeddings are never touched here (rules deny them anyway).
class FirestoreDogRepository implements DogRepository {
  FirestoreDogRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _dogs => _db.collection('dogs');

  Map<String, Object?> _detailFields(DogDetails d) => {
        'name': d.name,
        'sex': d.sex,
        'ageBand': d.ageBand,
        'earNotch': d.earNotch,
        'collar': d.collar,
        'temperamentTags': d.temperamentTags,
        if (d.areaLabel != null && d.areaLabel!.isNotEmpty)
          'areaLabel': d.areaLabel,
        if (d.notes != null && d.notes!.isNotEmpty) 'notes': d.notes,
      };

  Map<String, Object?> _photoFields(
    Uint8List bytes, {
    required String type,
    required String uploadedBy,
  }) =>
      {
        'type': type,
        'uploadedBy': uploadedBy,
        // TD-BETA-PHOTO: inline until Cloud Storage is provisioned.
        'inlineData': base64Encode(bytes),
        'createdAt': FieldValue.serverTimestamp(),
      };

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
    final dogRef = _dogs.doc();
    final batch = _db.batch();

    batch.set(dogRef, {
      ..._detailFields(draft.details),
      'status': 'active',
      'nosePrintStatus': draft.nosePrintStatus,
      // Denormalized hero for list cards; the full gallery lives in photo docs.
      if (draft.bodyPhotos.isNotEmpty)
        'photoBase64': base64Encode(draft.bodyPhotos.first),
      'registeredBy': registeredBy,
      // Server timestamp so ordering is authoritative regardless of device clocks.
      'createdAt': FieldValue.serverTimestamp(),
    });

    for (final photo in draft.bodyPhotos) {
      batch.set(dogRef.collection('photos').doc(),
          _photoFields(photo, type: 'body', uploadedBy: registeredBy));
    }
    for (final photo in draft.nosePhotos) {
      batch.set(dogRef.collection('photos').doc(),
          _photoFields(photo, type: 'nose', uploadedBy: registeredBy));
    }

    // One commit = the whole identity or none of it. Killing the app mid-wizard
    // leaves nothing public (F-003 AC2), because nothing is written until here.
    await batch.commit();
    return dogRef.id;
  }

  @override
  Future<Dog?> getDog(String id) async {
    final doc = await _dogs.doc(id).get();
    return doc.exists ? Dog.fromDoc(doc) : null;
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) {
    return _dogs
        .doc(dogId)
        .collection('photos')
        .orderBy('createdAt')
        .snapshots()
        .map((snap) => snap.docs.map(DogPhotoDoc.fromDoc).toList());
  }

  @override
  Future<void> updateDetails(String dogId, DogDetails details) {
    return _dogs.doc(dogId).update({
      ..._detailFields(details),
      // Rules require the server stamp on every update (no silent edits).
      'updatedAt': FieldValue.serverTimestamp(),
      // An emptied optional field is removed, not left stale.
      if (details.areaLabel == null || details.areaLabel!.isEmpty)
        'areaLabel': FieldValue.delete(),
      if (details.notes == null || details.notes!.isEmpty)
        'notes': FieldValue.delete(),
    });
  }

  @override
  Future<void> addBodyPhotos(
    String dogId,
    List<Uint8List> photos, {
    required String uploadedBy,
  }) async {
    if (photos.isEmpty) return;
    final dogRef = _dogs.doc(dogId);
    final batch = _db.batch();
    for (final photo in photos) {
      batch.set(dogRef.collection('photos').doc(),
          _photoFields(photo, type: 'body', uploadedBy: uploadedBy));
    }
    await batch.commit();
  }

  @override
  Future<void> addNosePhotos(
    String dogId,
    List<Uint8List> photos, {
    required String uploadedBy,
  }) async {
    if (photos.isEmpty) return;
    final dogRef = _dogs.doc(dogId);
    final batch = _db.batch();
    for (final photo in photos) {
      batch.set(dogRef.collection('photos').doc(),
          _photoFields(photo, type: 'nose', uploadedBy: uploadedBy));
    }
    batch.update(dogRef, {
      'nosePrintStatus': 'captured',
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }
}

/// Firestore handle. Overridable in tests.
final firestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

/// Overridden in tests with a fake, just like `authRepositoryProvider`.
final dogRepositoryProvider = Provider<DogRepository>(
  (ref) => FirestoreDogRepository(ref.watch(firestoreProvider)),
);

/// The live community of registered dogs. UI consumes the `AsyncValue` so
/// loading/error states are handled by construction (ADR-0016).
final dogsProvider = StreamProvider<List<Dog>>(
  (ref) => ref.watch(dogRepositoryProvider).watchDogs(),
);

/// One dog's photo docs (S-08 gallery).
final dogPhotosProvider = StreamProvider.family<List<DogPhotoDoc>, String>(
  (ref, dogId) => ref.watch(dogRepositoryProvider).watchPhotos(dogId),
);
