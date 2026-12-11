import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/images/image_pipeline.dart';
import '../../core/location/geohash.dart' show kGeohashPrecision;
import '../../core/location/place_trust.dart';
import '../../core/images/key_frame.dart';
import '../../core/state/keep_for.dart';
import '../ai_client/ai_client.dart';
import '../map/map_pin.dart';
import '../map/map_pin_repository.dart' show mapThumbFromHero;
import 'dog.dart';
import 'draft_photos.dart';
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_dog_repository.dart';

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
    this.city,
    this.breedLabel,
    this.kind,
  });

  final String name;
  final String sex;
  final String ageBand;
  final String earNotch;
  final String collar;
  final List<String> temperamentTags;
  final String? notes;
  final String? areaLabel;

  /// The town or city the area is in (round 3), so the area can be found.
  final String? city;

  /// The breed the registrant settled on — a slug from `kBreedDisplayNames`,
  /// pre-filled from the AI's estimate but owned by the person (F-009).
  ///
  /// Distinct from the dog document's `breedEstimate`, which only the AI
  /// service may write and which rules forbid clients from touching at all.
  /// Two fields rather than one because they answer different questions: what
  /// the model saw, and what the person who was standing there says.
  final String? breedLabel;

  /// Street dog or pet (ADR-0023). Null leaves an older dog's missing kind
  /// as it is.
  final DogKind? kind;
}

/// Everything the registration wizard captured (F-003): details + normalized
/// photo bytes. Held in memory until confirm — abandoning the wizard discards
/// it with zero public artifacts (AC2).
class DogDraft {
  const DogDraft({
    required this.details,
    this.bodyPhotos = const [],
    this.geohash,
    this.pinCell,
    this.placeSource,
    this.placeEvidence,
    this.dogId,
    this.keyFrame,
    this.photoFrames = const [],
    this.uploadedPhotoIds = const [],
    this.strayDraftIds = const [],
  });

  final DogDetails details;

  /// For each of [bodyPhotos], the draft photo doc it was already sent as
  /// while the wizard was open (ADR-0045), or null to write it at register.
  /// Shorter than [bodyPhotos] means the rest are not sent.
  final List<String?> uploadedPhotoIds;

  String? uploadedIdOf(int i) =>
      i < uploadedPhotoIds.length ? uploadedPhotoIds[i] : null;

  /// Draft photo ids sent under [dogId] that are none of its photos (removed
  /// or replaced in the wizard, their delete maybe lost): Register deletes
  /// them in the dog's batch, so no draft is left under a public dog.
  final List<String> strayDraftIds;

  /// This draft with [ids] as its [uploadedPhotoIds], and [strays] as its
  /// [strayDraftIds] when given.
  DogDraft withUploaded(List<String?> ids, {List<String>? strays}) => DogDraft(
        details: details,
        bodyPhotos: bodyPhotos,
        geohash: geohash,
        pinCell: pinCell,
        placeSource: placeSource,
        placeEvidence: placeEvidence,
        dogId: dogId,
        keyFrame: keyFrame,
        photoFrames: photoFrames,
        uploadedPhotoIds: ids,
        strayDraftIds: strays ?? strayDraftIds,
      );

  /// The id the dog will be saved under, made on the phone when the wizard
  /// starts ([newDogId]). Saving the same draft twice writes the same
  /// document, so a second tap or a retry can never make a second dog.
  /// Null lets Firestore pick one.
  final String? dogId;

  /// How the key photo, `bodyPhotos.first`, is framed. Its crop becomes the
  /// hero thumbnail and is stored as `keyPhotoCrop`/`keyPhotoFocus`.
  final KeyFrame? keyFrame;
  final List<Uint8List> bodyPhotos;

  /// Each photo's frame, in [bodyPhotos] order (round 5: every photo can be
  /// framed). Stored on its photo doc as `crop`; a shorter list or a null
  /// leaves that photo unframed.
  final List<KeyFrame?> photoFrames;

  KeyFrame? frameOf(int i) => i < photoFrames.length
      ? photoFrames[i]
      : (i == 0 ? keyFrame : null);

  /// Where this dog was registered, as a precision-5 geohash (~4.9 km cell), or
  /// null when the device wouldn't give a location. Stored on the dog as its
  /// approximate home area and used as a soft ranking signal on later scans
  /// (ADR-0008); never a precise position, never a history.
  final String? geohash;

  /// Where to put the dog on the map, already reduced to its kind's cell
  /// (geohash-7 street, geohash-6 pet), or null to leave it off (ADR-0023).
  final String? pinCell;

  /// Where the place came from (ADR-0047), stored with [geohash] as the
  /// dog's `placeSource` and `placeConfidence`.
  final PlaceSource? placeSource;

  /// The losing or open side of a conflict, stored as `placeEvidence`.
  final PlaceEvidence? placeEvidence;

  /// The round 3 `homeSource` written alongside, for older builds.
  String? get homeSource => placeSource?.legacyHomeSource;
}

const _idChars =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
final _idRandom = Random.secure();

/// A new dog id in Firestore's own auto-id shape (20 characters, 62 symbols),
/// made without a round trip so the wizard can hold it from the start.
String newDogId() =>
    String.fromCharCodes(List.generate(
        20, (_) => _idChars.codeUnitAt(_idRandom.nextInt(_idChars.length))));

/// A new photo id, the same shape: made by the caller, so a retry can send
/// the photo again under the id it had (L9).
String newPhotoId() => newDogId();

/// The inline copies of the photos not sent early, and the hero thumbnail
/// cut from the key photo. Pure Dart image work, so it runs off the UI
/// isolate ([compute]).
({List<String> inline, String? hero}) _preparePhotos(
    ({List<Uint8List> photos, Uint8List? key, KeyFrame? frame}) job) {
  final inline = [for (final photo in job.photos) _inlineOf(photo)];
  final key = job.key;
  final hero = key == null ? null : makeThumbnail(key, frame: job.frame);
  return (inline: inline, hero: hero == null ? null : base64Encode(hero));
}

/// One photo as the base64 a photo doc's `inlineData` holds (TD-BETA-PHOTO).
/// Throws [PhotoTooLargeException] if even a smaller copy can't fit the
/// rules' 900,000-character cap.
String _inlineOf(Uint8List photo) {
  final fitted = fitForInline(photo);
  if (fitted == null) throw const PhotoTooLargeException();
  return base64Encode(fitted);
}

/// Progress callback for [DogRepository.registerDog].
typedef PhotoSaved = void Function(int saved, int total);

/// The app's view of dog storage. Presentation/application depend only on this
/// interface, so the whole flow is exercisable without Firebase (ADR-0016) —
/// exactly as `AuthRepository` is.
abstract class DogRepository {
  /// All active dogs, newest first.
  Stream<List<Dog>> watchDogs();

  /// Registers a new dog. The dog doc, its map pin and its first photo land
  /// in one batch, so a failure there publishes nothing (F003-T5 / AC2). The
  /// other photos follow one write each, and [onPhotoSaved] reports every
  /// photo as the server confirms it (`saved` of `total`), so the screen can
  /// show real progress. If one of those later writes fails, the dog stays
  /// registered with the photos saved so far: the last report says how many.
  Future<String> registerDog(DogDraft draft,
      {required String registeredBy, PhotoSaved? onPhotoSaved});

  Future<Dog?> getDog(String id);

  /// The dog's photo docs, oldest first (registration order).
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId);

  /// Registrant edit (F-006): rewrites the identity fields. A map pin follows
  /// in the same batch: renamed with the dog, removed if the kind changes.
  /// A new [place] (round 3) moves the dog's ~5 km area and, if the dog is on
  /// the map with the same kind, its pin.
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place});

  /// The one-time fix-up of an older dog's place (round 3): [place] found
  /// from its area text, or null when the owner says the place it has is
  /// right (stored as `homeSource: checked`). Owner only, like any edit.
  /// [areaLabel] and [city], when given, replace the dog's area words too.
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city});

  /// Adds body photos from the profile's edit mode (F-006 / F-004, sb26):
  /// the same inline photo docs and AI indexing as registration. Throws
  /// [PhotoTooLargeException] before writing anything if one can't fit, and
  /// [PhotoNotAllowedException] when the photo filter refuses one (ADR-0052;
  /// the ones before it are saved). Returns how many are kept for a review
  /// before they show.
  ///
  /// [photoIds], one per photo, are the ids to save them under; give the same
  /// ones on a retry, and a photo the last try already saved is not added a
  /// second time (L9).
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy, List<String>? photoIds});

  /// Registrant edit (sb26): removes [photoId] through the AI service, which
  /// deletes the photo doc, any old Storage object and its search vector, so
  /// scans stop matching it. The service keeps a dog at `kMinDogPhotos` and
  /// refuses the key photo ([PhotoKeptException]): make another the key with
  /// [setKeyPhoto] first. Throws on failure.
  Future<void> deletePhoto(String dogId, String photoId);

  /// Registrant edit: makes [photoId] the key photo, framed by [frame].
  /// [photo] is that photo's bytes; the hero (and the map pin's thumbnail)
  /// is cut again from the frame, and the photo's own `crop` set, in the
  /// same batch. Also how the key photo is re-framed.
  Future<void> setKeyPhoto(String dogId,
      {required String photoId,
      required Uint8List photo,
      required KeyFrame frame});

  /// Registrant edit: re-frames [photoId], which is not the key photo (that
  /// goes through [setKeyPhoto], which also cuts the hero).
  Future<void> setPhotoFrame(String dogId,
      {required String photoId, required KeyFrame frame});

  /// The owner's "Archive" (ADR-0030). At once the dog is hidden from
  /// everyone else (the rules let only its registrant read it), from scan
  /// matches and from the map; it stays in the owner's Archive until they
  /// restore or delete it. The map pin goes in the same batch, which the
  /// rules require (`pinInStep`); deleting a pin that isn't there is a no-op,
  /// so this is safe for a dog that was never on the map.
  Future<void> archiveDog(String dogId);

  /// Brings an archived dog back, at any time. The map pin is not recreated:
  /// where the dog was seen lived only in the pin, so the owner puts it back
  /// on the map from the profile.
  Future<void> restoreDog(String dogId);

  /// The owner's "Delete for good" (ADR-0030): gone at once, with its photos,
  /// comments, map pin and search-index entries. Clients can't delete a dog
  /// under the rules, so this goes through the AI service. Returns true when
  /// an open report holds part of it back for review. Throws on failure.
  Future<bool> deleteDog(String dogId);

  /// The owner's archived dogs, for the Archive at the bottom of My Dogs.
  Stream<List<Dog>> watchRemovedDogs(String uid);

  /// The owner's active dogs, newest first, for My Dogs: its own query, so
  /// a dog never drops out of My Dogs because the app-wide list is full (H13).
  Stream<List<Dog>> watchMyDogs(String uid);
}

/// Where a dog lives, as the location picker set it: the cell at the dog's
/// pin precision and how it was set (`HomeSource`). Only the first five
/// characters go on the public dog document; the full cell only on the map
/// pin, which signed-in people alone can read.
class HomePlace {
  const HomePlace(
      {required this.cell,
      required this.source,
      this.placeSource,
      this.evidence});

  final String cell;

  /// The round 3 `HomeSource` (area, pin, here, checked).
  final String source;

  /// Where the place came from (ADR-0047), when the caller knows; else it is
  /// read from [source].
  final PlaceSource? placeSource;

  /// A conflict's other side, kept as `placeEvidence`.
  final PlaceEvidence? evidence;

  String get geohash => cell.substring(0, kGeohashPrecision);

  PlaceSource get trust =>
      placeSource ?? PlaceSource.ofLegacy(source, hasPlace: true)!;

  /// The dog fields a new place sets: the ~5 km cell, the round 3
  /// `homeSource` as given and the round 8 trust. An edit that has no
  /// evidence removes any older evidence, which was about the old place.
  Map<String, Object> dogFields() => {
        'approxLocation': {'geohash': geohash},
        ...placeTrustFields(trust, evidence, removeEvidence: true),
        'homeSource': source,
      };
}

/// The trust fields of a dog (ADR-0047): `placeSource`, its
/// `placeConfidence`, the older `homeSource`, and `placeEvidence` when there
/// is any ([removeEvidence]: delete it when there is none, for updates).
Map<String, Object> placeTrustFields(PlaceSource source, PlaceEvidence? evidence,
        {bool removeEvidence = false}) =>
    {
      'homeSource': source.legacyHomeSource,
      'placeSource': source.name,
      'placeConfidence': source.confidence.name,
      if (evidence != null)
        'placeEvidence': evidence.toMap()
      else if (removeEvidence)
        'placeEvidence': FieldValue.delete(),
    };

/// The real repository — the only layer that talks to Firestore for dogs.
/// Returns domain [Dog]s, never `DocumentSnapshot`s (frontend.md). AI-written
/// `breedEstimate`/embeddings are never touched here (rules deny them anyway).
class FirestoreDogRepository implements DogRepository, DraftPhotoStore {
  FirestoreDogRepository(this._db, this._storage, this._aiClient);

  final FirebaseFirestore _db;
  // Unused while photos are inline (TD-BETA-PHOTO, 2026-11-16); kept so the
  // Storage path comes back as a two-line change once billing is sorted.
  // ignore: unused_field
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
        if (d.city != null && d.city!.isNotEmpty) 'city': d.city,
        if (d.notes != null && d.notes!.isNotEmpty) 'notes': d.notes,
        if (d.breedLabel != null && d.breedLabel!.isNotEmpty)
          'breedLabel': d.breedLabel,
        if (d.kind != null) 'kind': d.kind!.name,
      };

  Map<String, Object?> _photoFields({
    required String inlineData,
    required String type,
    required String uploadedBy,
    KeyFrame? frame,
  }) =>
      {
        'type': type,
        'uploadedBy': uploadedBy,
        'inlineData': inlineData,
        'crop': ?frame?.toCrop(),
        'createdAt': FieldValue.serverTimestamp(),
      };

  /// Where the AI service looks for the photo. It derives this itself from the
  /// URL (BUG-009); the app still sends it because older builds did.
  static String _canonicalPath(String dogId, String photoId) =>
      'dogs/$dogId/photos/$photoId.jpg';

  /// Cap on `watchDogs()` (BUG-015). The query had no limit at all, and every
  /// document carries a base64 hero — so a scan, which re-reads the whole
  /// collection, cost the entire corpus in bytes each time. A cap is not the
  /// real fix (that is paging, or not shipping heroes in the list query), but
  /// it turns an unbounded cost into a bounded one, which is what matters
  /// before a pilot puts real dogs in there.
  static const int maxWatchedDogs = 200;

  /// My Dogs' cap: far above what one person registers. On Firestore (read
  /// only since 2026-12) the cap is taken before the sort, so past it which
  /// dogs show is not by age.
  static const int maxOwnDogs = 500;

  /// A dog whose server time hasn't come back yet (null) is the newest.
  static int _newestFirst(DateTime? a, DateTime? b) {
    if (a == null || b == null) return (a == null ? 0 : 1) - (b == null ? 0 : 1);
    return b.compareTo(a);
  }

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
    PhotoSaved? onPhotoSaved,
  }) async {
    // The draft's own id when it has one, so a repeat of the same draft
    // overwrites instead of adding a dog (the duplicate Fofo, 2026-11-16).
    final dogRef = _dogs.doc(draft.dogId);

    // A photo sent early (ADR-0045) keeps the id of its draft; the rest get
    // new ones and are written here, as before.
    final total = draft.bodyPhotos.length;
    final bodyRefs = [
      for (var i = 0; i < total; i++)
        dogRef.collection('photos').doc(draft.uploadedIdOf(i)),
    ];
    final fresh = [
      for (var i = 0; i < total; i++)
        if (draft.uploadedIdOf(i) == null) i,
    ];
    // Decoding and re-encoding in pure Dart froze the UI on the main isolate.
    final prepared = await compute(_preparePhotos, (
      photos: [for (final i in fresh) draft.bodyPhotos[i]],
      key: total == 0 ? null : draft.bodyPhotos.first,
      frame: draft.keyFrame,
    ));
    final bodyInline = {
      for (var j = 0; j < fresh.length; j++) fresh[j]: prepared.inline[j],
    };
    final heroB64 = prepared.hero;

    final batch = _db.batch();
    batch.set(dogRef, {
      ..._detailFields(draft.details),
      'status': 'active',
      if (draft.geohash != null) 'approxLocation': {'geohash': draft.geohash},
      if (draft.geohash != null && draft.placeSource != null)
        ...placeTrustFields(draft.placeSource!, draft.placeEvidence),
      // Denormalized hero for list cards; the full gallery lives in photo docs.
      // A *thumbnail*, never the full photo — see BUG-015 and `makeThumbnail`.
      // The old comment here claimed the full photo could fail the batch
      // outright; on real photographs it could not, and that claim is
      // retracted. What is true: its size was content-dependent and unguarded
      // against firestore.rules' 900,000-char cap, and every dog in the list
      // view downloads this field on every scan. Null (an unencodable or
      // stubbornly large frame) simply omits the hero.
      'photoBase64': ?heroB64,
      // The key photo is always the first one, which commits in this batch,
      // so primaryPhotoId never points at a photo that isn't there.
      if (bodyRefs.isNotEmpty) 'primaryPhotoId': bodyRefs.first.id,
      if (bodyRefs.isNotEmpty && draft.keyFrame != null) ...{
        'keyPhotoCrop': draft.keyFrame!.toCrop(),
        'keyPhotoFocus': draft.keyFrame!.toFocus(),
      },
      'registeredBy': registeredBy,
      // Server timestamp so ordering is authoritative regardless of device clocks.
      'createdAt': FieldValue.serverTimestamp(),
    });

    Map<String, Object?> photo(int i) => _photoFields(
        inlineData: bodyInline[i]!,
        type: 'body',
        uploadedBy: registeredBy,
        frame: draft.frameOf(i));
    // Every photo already sent becomes the dog's in this batch: its draft
    // mark goes and its frame is set. Only a few bytes each, and with the
    // dog, so the dog never shows with half its photos.
    var inBatch = 0;
    for (var i = 0; i < total; i++) {
      if (draft.uploadedIdOf(i) == null) continue;
      batch.update(bodyRefs[i], {
        'draft': FieldValue.delete(),
        'crop': ?draft.frameOf(i)?.toCrop(),
      });
      inBatch++;
    }
    // Drafts of photos removed in the wizard whose delete may not have
    // landed: gone with the dog's publication, never visible under it. One
    // already deleted is no failure (firestore.rules).
    for (final id in draft.strayDraftIds) {
      batch.delete(dogRef.collection('photos').doc(id));
    }
    // The first photo rides with the dog, so a registered dog always has one.
    final firstFresh = fresh.isNotEmpty && fresh.first == 0;
    if (firstFresh) {
      batch.set(bodyRefs.first, photo(0));
      inBatch++;
    }

    // The map pin goes in the same batch: the rules check it against the dog
    // as it will be after this commit (ADR-0023).
    final kind = draft.details.kind;
    if (draft.pinCell != null && kind != null) {
      batch.set(
        _db.collection('mapPins').doc(dogRef.id),
        newPinFields(
          cell: draft.pinCell!,
          kind: kind,
          name: draft.details.name,
          thumb: heroB64 == null ? null : mapThumbFromHero(heroB64),
        ),
      );
    }

    // Indexing is best-effort and never waited for (2026-11-16): the person
    // watched a spinner through the AI service's cold start (~15 s measured)
    // for a step that cannot fail the registration. The calls never throw
    // (AiClient.indexPhoto), and backfill_embeddings.py catches any that
    // don't land.
    void index(int i) => unawaited(_aiClient.indexPhoto(dogRef.id,
        bodyRefs[i].id, _canonicalPath(dogRef.id, bodyRefs[i].id)));

    // The dog, its pin and its first photo: all of it or none. Killing the
    // app mid-wizard leaves nothing public (F-003 AC2).
    try {
      await batch.commit();
    } on FirebaseException catch (e) {
      // A draft gone from the server (the upkeep job deletes drafts after a
      // day, ADR-0045): nothing of this batch was written, so write every
      // photo here instead, and delete the drafts that are left.
      if (e.code != 'not-found' || draft.uploadedPhotoIds.isEmpty) rethrow;
      return registerDog(
          draft.withUploaded(const [], strays: [
            ...draft.strayDraftIds,
            ...draft.uploadedPhotoIds.whereType<String>(),
          ]),
          registeredBy: registeredBy, onPhotoSaved: onPhotoSaved);
    }
    var saved = inBatch;
    if (total > 0) {
      onPhotoSaved?.call(saved, total);
      for (var i = 0; i < total; i++) {
        if (draft.uploadedIdOf(i) != null || (i == 0 && firstFresh)) index(i);
      }
    }

    // The rest one at a time (each ~300k characters inline), so progress is
    // the server's own confirmation per photo rather than a guess. Photo
    // rules check the dog with getAfter(), which a lone write satisfies now
    // that the dog exists.
    for (final i in fresh) {
      if (i == 0) continue;
      try {
        await bodyRefs[i].set(photo(i));
      } catch (_) {
        // The dog is registered; the missing photos can be added from the
        // profile, and the last progress report says how many landed.
        break;
      }
      onPhotoSaved?.call(++saved, total);
      index(i);
    }

    return dogRef.id;
  }

  @override
  String newDraftPhotoId(String dogId) =>
      _dogs.doc(dogId).collection('photos').doc().id;

  @override
  Future<void> uploadDraftPhoto(String dogId, String photoId, Uint8List bytes,
      {required String uploadedBy}) async {
    // The same re-encoding as at register, off the UI isolate.
    final inline = await compute(_inlineOf, bytes);
    await _dogs.doc(dogId).collection('photos').doc(photoId).set({
      'type': 'body',
      'uploadedBy': uploadedBy,
      'inlineData': inline,
      'draft': true,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> deleteDraftPhoto(String dogId, String photoId) =>
      _dogs.doc(dogId).collection('photos').doc(photoId).delete();

  @override
  Future<bool> dogExists(String dogId) async => await getDog(dogId) != null;

  @override
  Future<Dog?> getDog(String id) async {
    try {
      final doc = await _dogs.doc(id).get();
      return doc.exists ? Dog.fromDoc(doc) : null;
    } on FirebaseException catch (e) {
      // Someone else's archived dog, or a deleted one, is unreadable under
      // the rules (ADR-0030). To this caller it doesn't exist.
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) {
    return _dogs
        .doc(dogId)
        .collection('photos')
        .orderBy('createdAt')
        .snapshots()
        .map((snap) => [
              for (final doc in snap.docs)
                if (isDogPhoto(doc.data())) DogPhotoDoc.fromDoc(doc),
            ]);
  }

  @override
  Future<void> updateDetails(String dogId, DogDetails details,
      {HomePlace? place}) async {
    final pinRef = _db.collection('mapPins').doc(dogId);
    final docs = await Future.wait([pinRef.get(), _dogs.doc(dogId).get()]);
    final pin = docs[0].data();

    final batch = _db.batch();
    batch.update(_dogs.doc(dogId), {
      ..._detailFields(details),
      // Rules require the server stamp on every update (no silent edits).
      'updatedAt': FieldValue.serverTimestamp(),
      // An emptied optional field is removed, not left stale.
      if (details.areaLabel == null || details.areaLabel!.isEmpty)
        'areaLabel': FieldValue.delete(),
      if (details.city == null || details.city!.isEmpty)
        'city': FieldValue.delete(),
      if (details.notes == null || details.notes!.isEmpty)
        'notes': FieldValue.delete(),
      if (details.breedLabel == null || details.breedLabel!.isEmpty)
        'breedLabel': FieldValue.delete(),
      if (place != null) ...place.dogFields(),
    });

    // The rules refuse a dog edit that leaves its pin out of step. A new kind
    // takes the dog off the map (the cell size differs; the registrant puts it
    // back from the profile). A new name renames the pin, keeping its cell
    // and time, and its thumbnail is made again from the current hero. A new
    // place moves the pin there, as a fresh placing.
    if (pin != null) {
      final kind = details.kind ?? DogKind.parse(pin['kind']);
      if (details.kind != null && details.kind!.name != pin['kind']) {
        batch.delete(pinRef);
      } else if (place != null &&
          kind != null &&
          place.cell.length == kind.pinPrecision &&
          place.cell != pin['cell']) {
        final thumb =
            mapThumbFromHero(docs[1].data()?['photoBase64'] as String?);
        batch.set(
            pinRef,
            newPinFields(
                cell: place.cell,
                kind: kind,
                name: details.name,
                thumb: thumb));
      } else {
        final thumb =
            mapThumbFromHero(docs[1].data()?['photoBase64'] as String?);
        batch.update(pinRef, {'name': details.name, 'thumb': ?thumb});
      }
    }
    await batch.commit();
  }

  @override
  Future<void> fixHome(String dogId, HomePlace? place,
      {String? areaLabel, String? city}) async {
    final dogRef = _dogs.doc(dogId);
    if (place == null) {
      await dogRef.update({
        // The owner vouched for the place it has.
        ...placeTrustFields(PlaceSource.pinned, null),
        'homeSource': HomeSource.checked,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      return;
    }
    final pinRef = _db.collection('mapPins').doc(dogId);
    final docs = await Future.wait([pinRef.get(), dogRef.get()]);
    final pin = docs[0].data();
    final dog = docs[1].data() ?? const <String, dynamic>{};
    final batch = _db.batch()
      ..update(dogRef, {
        ...place.dogFields(),
        'updatedAt': FieldValue.serverTimestamp(),
        if (areaLabel != null)
          'areaLabel': areaLabel.isEmpty ? FieldValue.delete() : areaLabel,
        if (city != null) 'city': city.isEmpty ? FieldValue.delete() : city,
      });
    // An older pin sits where the phone was when it was placed. Move it to
    // the place found, at today's precision (an older, coarser pin becomes
    // a finer one).
    final kind = DogKind.parse(pin?['kind']);
    if (pin != null && kind != null && place.cell.length >= kind.pinPrecision) {
      final cell = place.cell.substring(0, kind.pinPrecision);
      if (cell != pin['cell']) {
        batch.set(
            pinRef,
            newPinFields(
                cell: cell,
                kind: kind,
                name: dog['name'] as String? ?? pin['name'] as String,
                thumb: mapThumbFromHero(dog['photoBase64'] as String?)));
      }
    }
    await batch.commit();
  }

  @override
  Future<void> archiveDog(String dogId) async {
    final batch = _db.batch()
      ..delete(_db.collection('mapPins').doc(dogId))
      ..update(_dogs.doc(dogId), {
        'status': 'archived',
        'archivedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    await batch.commit();    // Out of scans now, not at the next index reconcile (best effort).
    unawaited(_aiClient.dropFromSearch(dogId));
  }

  @override
  Future<void> restoreDog(String dogId) => _dogs.doc(dogId).update({
        'status': 'active',
        'archivedAt': FieldValue.delete(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  @override
  Future<bool> deleteDog(String dogId) => _aiClient.deleteDog(dogId);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) => _dogs
      .where('registeredBy', isEqualTo: uid)
      .where('status', isEqualTo: 'active')
      .limit(maxOwnDogs)
      .snapshots()
      // Sorted here: ordering in the query would need a composite index.
      .map((snap) => snap.docs.map(Dog.fromDoc).toList()
        ..sort((a, b) => _newestFirst(a.createdAt, b.createdAt)));

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => _dogs
      .where('registeredBy', isEqualTo: uid)
      .where('status', isEqualTo: 'archived')
      .limit(50)
      .snapshots()
      .map((snap) => snap.docs.map(Dog.fromDoc).toList());

  @override
  Future<int> addBodyPhotos(
    String dogId,
    List<Uint8List> photos, {
    required String uploadedBy,
    List<String>? photoIds,
  }) async {
    if (photos.isEmpty) return 0;
    final dogRef = _dogs.doc(dogId);
    final refs = [for (final _ in photos) dogRef.collection('photos').doc()];
    // The same re-encoding as at register, off the UI isolate.
    final inline = (await compute(_preparePhotos,
            (photos: photos, key: null, frame: null)))
        .inline;

    final batch = _db.batch();
    for (var i = 0; i < refs.length; i++) {
      batch.set(refs[i],
          _photoFields(inlineData: inline[i], type: 'body', uploadedBy: uploadedBy));
    }
    await batch.commit();

    // Best effort and not waited for, as at register: the calls never throw,
    // and backfill_embeddings.py catches any that don't land.
    for (final ref in refs) {
      unawaited(_aiClient.indexPhoto(dogId, ref.id, _canonicalPath(dogId, ref.id)));
    }
    return 0; // Firebase has no photo filter (frozen, ADR-0049)
  }

  @override
  Future<void> deletePhoto(String dogId, String photoId) =>
      _aiClient.deletePhoto(dogId, photoId);

  @override
  Future<void> setKeyPhoto(
    String dogId, {
    required String photoId,
    required Uint8List photo,
    required KeyFrame frame,
  }) async {
    final hero = await compute(_heroFor, (photo: photo, frame: frame));
    final heroB64 = hero == null ? null : base64Encode(hero);
    final pinRef = _db.collection('mapPins').doc(dogId);
    final pin = await pinRef.get();

    final batch = _db.batch();
    batch.update(_dogs.doc(dogId), {
      'primaryPhotoId': photoId,
      'keyPhotoCrop': frame.toCrop(),
      'keyPhotoFocus': frame.toFocus(),
      'photoBase64': ?heroB64,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // The map shows the same picture as the profile.
    final thumb = heroB64 == null ? null : mapThumbFromHero(heroB64);
    if (pin.exists && thumb != null) batch.update(pinRef, {'thumb': thumb});
    batch.update(_dogs.doc(dogId).collection('photos').doc(photoId),
        {'crop': frame.toCrop()});
    await batch.commit();
  }

  @override
  Future<void> setPhotoFrame(String dogId,
          {required String photoId, required KeyFrame frame}) =>
      _dogs
          .doc(dogId)
          .collection('photos')
          .doc(photoId)
          .update({'crop': frame.toCrop()});
}

/// Whether a photo doc is one of its dog's photos. A draft (ADR-0045) under a
/// registered dog is a leftover (Register deletes the ones it knows of, the
/// upkeep job the rest after a day), never one of its photos: every reader
/// of `dogs/{id}/photos` goes through this.
bool isDogPhoto(Map<String, dynamic> data) => data['draft'] != true;

Uint8List? _heroFor(({Uint8List photo, KeyFrame frame}) job) =>
    makeThumbnail(job.photo, frame: job.frame);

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
  (ref) => kSupabase
      ? SupabaseDogRepository(ref.watch(supabaseClientProvider), ref.watch(aiClientProvider))
      : FirestoreDogRepository(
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
/// autoDispose: the channel closes a minute after the dog's page does (M20).
final dogPhotosProvider = StreamProvider.autoDispose.family<List<DogPhotoDoc>, String>(
  (ref, dogId) {
    keepFor(ref, kPageKeep);
    return ref.watch(dogRepositoryProvider).watchPhotos(dogId);
  },
);

/// A photo that stays over the inline cap even at the smallest size we try.
/// Rare (a 1280 px JPEG at quality 80 is ~150–400 KB); the wizard shows it as
/// "that photo is too large, try another".
class PhotoTooLargeException implements Exception {
  const PhotoTooLargeException();
  @override
  String toString() => 'That photo is too large. Please try another one.';
}
