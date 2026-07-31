import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/images/image_pipeline.dart';
import '../ai_client/ai_client.dart';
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
    this.breedLabel,
  });

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String? notes;
  final String? areaLabel;

  /// The breed the registrant settled on — a slug from `kBreedDisplayNames`,
  /// pre-filled from the AI's estimate but owned by the person (F-009).
  ///
  /// Distinct from the dog document's `breedEstimate`, which only the AI
  /// service may write and which rules forbid clients from touching at all.
  /// Two fields rather than one because they answer different questions: what
  /// the model saw, and what the person who was standing there says.
  final String? breedLabel;
}

/// Everything the registration wizard captured (F-003): details + normalized
/// photo bytes. Held in memory until confirm — abandoning the wizard discards
/// it with zero public artifacts (AC2).
class DogDraft {
  const DogDraft({
    required this.details,
    this.bodyPhotos = const [],
    this.nosePhotos = const [],
    this.geohash,
  });

  final DogDetails details;
  final List<Uint8List> bodyPhotos;
  final List<Uint8List> nosePhotos;

  /// Where this dog was registered, as a precision-5 geohash (~4.9 km cell), or
  /// null when the device wouldn't give a location. Stored on the dog as its
  /// approximate home area and used as a soft ranking signal on later scans
  /// (ADR-0008); never a precise position, never a history.
  final String? geohash;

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
  FirestoreDogRepository(this._db, this._storage, this._aiClient);

  final FirebaseFirestore _db;
  final FirebaseStorage _storage;
  final AiClient _aiClient;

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
        if (d.breedLabel != null && d.breedLabel!.isNotEmpty)
          'breedLabel': d.breedLabel,
      };

  Map<String, Object?> _photoFields({
    required String storagePath,
    required String type,
    required String uploadedBy,
  }) =>
      {
        'type': type,
        'uploadedBy': uploadedBy,
        'storagePath': storagePath,
        'createdAt': FieldValue.serverTimestamp(),
      };

  /// `dogs/{dogId}/photos/{photoId}.jpg` for body/face, `dogs/{dogId}/nose/…`
  /// for nose prints (data-model.md § Cloud Storage layout). Uploaded before
  /// any Firestore write so a failed upload leaves nothing public, matching
  /// the batch's own all-or-nothing intent.
  Future<String> _uploadPhoto(
    Uint8List bytes, {
    required String dogId,
    required String photoId,
    required String type,
  }) async {
    final folder = type == 'nose' ? 'nose' : 'photos';
    final path = 'dogs/$dogId/$folder/$photoId.jpg';
    await _storage
        .ref(path)
        .putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return path;
  }

  /// Cap on `watchDogs()` (BUG-015). The query had no limit at all, and every
  /// document carries a base64 hero — so a scan, which re-reads the whole
  /// collection, cost the entire corpus in bytes each time. A cap is not the
  /// real fix (that is paging, or not shipping heroes in the list query), but
  /// it turns an unbounded cost into a bounded one, which is what matters
  /// before a pilot puts real dogs in there.
  static const int maxWatchedDogs = 200;

  @override
  Stream<List<Dog>> watchDogs() {
    return _dogs
        .where('status', isEqualTo: 'active')
        .orderBy('createdAt', descending: true)
        .limit(maxWatchedDogs)
        .snapshots()
        .map((snap) => snap.docs.map(Dog.fromDoc).toList());
  }

  @override
  Future<String> registerDog(
    DogDraft draft, {
    required String registeredBy,
  }) async {
    final dogRef = _dogs.doc();

    // Pre-generate photo doc ids so each Storage path is known before any
    // Firestore write (data-model.md layout), and upload first so a failed
    // upload leaves nothing public — same all-or-nothing intent as the batch.
    final bodyRefs = [
      for (final _ in draft.bodyPhotos) dogRef.collection('photos').doc(),
    ];
    final noseRefs = [
      for (final _ in draft.nosePhotos) dogRef.collection('photos').doc(),
    ];
    final bodyPaths = <String>[];
    for (var i = 0; i < draft.bodyPhotos.length; i++) {
      bodyPaths.add(await _uploadPhoto(draft.bodyPhotos[i],
          dogId: dogRef.id, photoId: bodyRefs[i].id, type: 'body'));
    }
    final nosePaths = <String>[];
    for (var i = 0; i < draft.nosePhotos.length; i++) {
      nosePaths.add(await _uploadPhoto(draft.nosePhotos[i],
          dogId: dogRef.id, photoId: noseRefs[i].id, type: 'nose'));
    }

    final hero = draft.bodyPhotos.isEmpty
        ? null
        : makeThumbnail(draft.bodyPhotos.first);

    final batch = _db.batch();
    batch.set(dogRef, {
      ..._detailFields(draft.details),
      'status': 'active',
      if (draft.geohash != null) 'approxLocation': {'geohash': draft.geohash},
      'nosePrintStatus': draft.nosePrintStatus,
      // Denormalized hero for list cards; the full gallery lives in photo docs.
      // A *thumbnail*, never the full photo — see BUG-015 and `makeThumbnail`.
      // The old comment here claimed the full photo could fail the batch
      // outright; on real photographs it could not, and that claim is
      // retracted. What is true: its size was content-dependent and unguarded
      // against firestore.rules' 900,000-char cap, and every dog in the list
      // view downloads this field on every scan. Null (an unencodable or
      // stubbornly large frame) simply omits the hero.
      if (hero != null) 'photoBase64': base64Encode(hero),
      'registeredBy': registeredBy,
      // Server timestamp so ordering is authoritative regardless of device clocks.
      'createdAt': FieldValue.serverTimestamp(),
    });

    for (var i = 0; i < bodyRefs.length; i++) {
      batch.set(
          bodyRefs[i],
          _photoFields(
              storagePath: bodyPaths[i], type: 'body', uploadedBy: registeredBy));
    }
    for (var i = 0; i < noseRefs.length; i++) {
      batch.set(
          noseRefs[i],
          _photoFields(
              storagePath: nosePaths[i], type: 'nose', uploadedBy: registeredBy));
    }

    // One commit = the whole identity or none of it. Killing the app mid-wizard
    // leaves nothing public (F-003 AC2), because nothing is written until here.
    await batch.commit();

    // Best-effort, and in parallel (BUG-018): these were awaited one after
    // another, so registering five photos meant five sequential round-trips to
    // a scale-to-zero service — the first of which pays a cold start — with the
    // person watching a spinner the whole time. They are independent calls that
    // never throw (see AiClient.indexPhoto's doc comment), so there was never a
    // reason to serialize them.
    await Future.wait([
      for (var i = 0; i < bodyRefs.length; i++)
        _aiClient.indexPhoto(dogRef.id, bodyRefs[i].id, bodyPaths[i]),
    ]);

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
      if (details.breedLabel == null || details.breedLabel!.isEmpty)
        'breedLabel': FieldValue.delete(),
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
    final refs = [for (final _ in photos) dogRef.collection('photos').doc()];
    final paths = <String>[];
    for (var i = 0; i < photos.length; i++) {
      paths.add(await _uploadPhoto(photos[i],
          dogId: dogId, photoId: refs[i].id, type: 'body'));
    }

    final batch = _db.batch();
    for (var i = 0; i < refs.length; i++) {
      batch.set(refs[i],
          _photoFields(storagePath: paths[i], type: 'body', uploadedBy: uploadedBy));
    }
    await batch.commit();

    await Future.wait([
      for (var i = 0; i < refs.length; i++)
        _aiClient.indexPhoto(dogId, refs[i].id, paths[i]),
    ]);
  }

  @override
  Future<void> addNosePhotos(
    String dogId,
    List<Uint8List> photos, {
    required String uploadedBy,
  }) async {
    if (photos.isEmpty) return;
    final dogRef = _dogs.doc(dogId);
    final refs = [for (final _ in photos) dogRef.collection('photos').doc()];
    final paths = <String>[];
    for (var i = 0; i < photos.length; i++) {
      paths.add(await _uploadPhoto(photos[i],
          dogId: dogId, photoId: refs[i].id, type: 'nose'));
    }

    final batch = _db.batch();
    for (var i = 0; i < refs.length; i++) {
      batch.set(refs[i],
          _photoFields(storagePath: paths[i], type: 'nose', uploadedBy: uploadedBy));
    }
    batch.update(dogRef, {
      'nosePrintStatus': 'captured',
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    // Nose photos are never indexed (ADR-0009: nose matching stays out of V1).
  }
}

/// Firestore handle. Overridable in tests.
final firestoreProvider = Provider<FirebaseFirestore>(
  (ref) => FirebaseFirestore.instance,
);

/// Cloud Storage handle. A provider rather than a direct
/// `FirebaseStorage.instance` call so anything that deletes objects — account
/// deletion above all — is drivable in a test without touching a real bucket.
final storageProvider = Provider<FirebaseStorage>(
  (ref) => FirebaseStorage.instance,
);

/// Overridden in tests with a fake, just like `authRepositoryProvider`.
final dogRepositoryProvider = Provider<DogRepository>(
  (ref) => FirestoreDogRepository(
    ref.watch(firestoreProvider),
    ref.watch(storageProvider),
    ref.watch(aiClientProvider),
  ),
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
