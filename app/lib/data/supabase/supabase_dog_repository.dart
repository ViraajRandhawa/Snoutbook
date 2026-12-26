import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/format/text_limits.dart';
import '../../core/images/image_pipeline.dart';
import '../../core/images/key_frame.dart';
import '../../core/location/place_trust.dart';
import '../ai_client/ai_client.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart';
import '../dogs/draft_photos.dart';
import '../map/map_pin.dart';
import '../map/map_pin_repository.dart' show mapThumbFromHero;
import 'rows.dart';
import '../../core/errors/crash_reporter.dart';

const _bucket = 'dog-photos';

/// Dogs on Supabase (ADR-0049). Photos are objects in the `dog-photos`
/// bucket (`<dog>/<photo>.jpg`), no longer inline base64, and only the AI
/// service writes them, after its explicit-photo filter (ADR-0052; berry, or
/// Modal when berry is down, ADR-0053); the hero thumbnail stays inline on
/// the dog, vouched for by the service first. A registration uploads its photos first and then
/// writes the dog, its photos and its pin in one call (`register_dog`), so a
/// failure publishes nothing; stray uploads are swept after 24 h on berry.
class SupabaseDogRepository implements DogRepository, DraftPhotoStore {
  SupabaseDogRepository(this._db, this._aiClient);
  final sb.SupabaseClient _db;
  final AiClient _aiClient;

  static const int maxWatchedDogs = 200;

  sb.StorageFileApi get _photos => _db.storage.from(_bucket);
  static String objectName(String dogId, String photoId) => '$dogId/$photoId.jpg';
  static String _canonicalPath(String dogId, String photoId) =>
      'dogs/$dogId/photos/$photoId.jpg';

  /// A dogs row in the Firestore document's shape, for [Dog.fromMap].
  static Map<String, dynamic> dogMap(Map<String, dynamic> row) {
    final m = camelKeys(row);
    final gh = m.remove('approxGeohash');
    if (gh != null) m['approxLocation'] = {'geohash': gh};
    return m;
  }

  /// The columns [dog] reads, and no more, so the database can grant
  /// clients these columns only (planned, sb37; a `select *` is refused
  /// then). Not read: deleted_by, purge_held_at, deleted_at, place_evidence,
  /// place_confidence, key_photo_focus, updated_at.
  static const readColumns = 'id, name, status, sex, age_band, ear_notch, collar, '
      'temperament_tags, notes, area_label, city, home_source, place_source, '
      'approx_geohash, kind, photo_base64, nose_print_status, primary_photo_id, '
      'key_photo_crop, registered_by, created_at, breed_label, breed_estimate, '
      'archived_at';

  static Dog dog(Map<String, dynamic> row) => Dog.fromMap(row['id'] as String, dogMap(row));

  /// Firestore-shaped write fields as columns: snake_case keys, the area cell
  /// flattened, and a deleted field (a [FieldValue]) as null.
  static Map<String, Object?> columns(Map<String, Object?> fields) {
    final out = <String, Object?>{};
    for (final e in fields.entries) {
      if (e.key == 'approxLocation') {
        out['approx_geohash'] = (e.value as Map?)?['geohash'];
        continue;
      }
      out[snake(e.key)] = e.value is FieldValue ? null : e.value;
    }
    return out;
  }

  static String? _place(String? s) =>
      s == null ? null : clampRunes(s, kMaxPlaceLength);

  static String snake(String k) =>
      k.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');

  static Map<String, Object?> detailColumns(DogDetails d) {
    String? opt(String? s) => (s == null || s.isEmpty) ? null : s;
    return {
      'name': d.name,
      'sex': d.sex,
      'age_band': d.ageBand,
      'ear_notch': d.earNotch,
      'collar': d.collar,
      'temperament_tags': d.temperamentTags,
      // The database allows 60 (H4); a longer place is cut, not refused.
      'area_label': opt(_place(d.areaLabel)),
      'city': opt(_place(d.city)),
      'notes': opt(d.notes),
      'breed_label': opt(d.breedLabel),
      if (d.kind != null) 'kind': d.kind!.name,
    };
  }

  /// Only the AI service writes dog photos (ADR-0052): it checks the photo
  /// with its explicit-photo filter and stores it, or keeps it for a review
  /// (true), or refuses it ([PhotoNotAllowedException]). The same id again
  /// replaces it.
  Future<bool> _upload(String dogId, String photoId, Uint8List jpeg) =>
      _aiClient.uploadPhoto(dogId, photoId, jpeg);

  /// Inline images (the hero, the map thumbnail) are vouched for by berry
  /// before they are written; the database refuses any other (ADR-0052).
  Future<void> _vouch(List<String?> images) =>
      _aiClient.checkImages([for (final i in images) ?i]);

  /// A write the filter refused in the database: a held key photo (P0451) or
  /// an inline image nobody vouched for (P0452). Both mean "another photo".
  static Future<T> _filtered<T>(Future<T> Function() write) async {
    try {
      return await write();
    } on sb.PostgrestException catch (e) {
      if (e.code == 'P0451') throw const KeyPhotoInReviewException();
      if (e.code == 'P0452') throw const PhotoNotAllowedException();
      rethrow;
    }
  }

  @override
  Stream<List<Dog>> watchDogs() => watchRead(_db, 'dogs', () async {
        final rows = await _db
            .from('dogs')
            .select(readColumns)
            .eq('status', 'active')
            .order('created_at', ascending: false)
            .limit(maxWatchedDogs);
        return rows.map(dog).toList();
      });

  /// How long the app waits for `register_dog` before Add says so and is
  /// free again (H2). A retry first asks whether the dog is there.
  static const registerTimeout = Duration(seconds: 30);

  /// The id a photo Register sends itself was given, and whether it reached
  /// the server, per photo (the wizard keeps the same bytes): a retried Add
  /// sends a photo under the id it had, and not again once it is there (M2).
  final _inline = Expando<({String dogId, String id, bool sent})>();

  @override
  Future<String> registerDog(DogDraft draft,
          {required String registeredBy, PhotoSaved? onPhotoSaved}) =>
      _register(draft, registeredBy: registeredBy, onPhotoSaved: onPhotoSaved);

  /// [resent]: this is the one retry after "photo … was not uploaded".
  Future<String> _register(DogDraft draft,
      {required String registeredBy,
      PhotoSaved? onPhotoSaved,
      bool resent = false}) async {
    // A draft with no id yet is a new dog: a Firestore-style auto id.
    final dogId = draft.dogId ?? newDraftPhotoId('');
    final total = draft.bodyPhotos.length;
    ({String dogId, String id, bool sent})? inline(int i) {
      final had = _inline[draft.bodyPhotos[i]];
      return had?.dogId == dogId ? had : null;
    }

    final ids = [
      for (var i = 0; i < total; i++)
        draft.uploadedIdOf(i) ?? inline(i)?.id ?? newDraftPhotoId(dogId),
    ];
    final fresh = [
      for (var i = 0; i < total; i++)
        if (draft.uploadedIdOf(i) == null && inline(i)?.sent != true) i,
    ];
    final prepared = await compute(_prepare, (
      photos: [for (final i in fresh) draft.bodyPhotos[i]],
      key: total == 0 ? null : draft.bodyPhotos.first,
      frame: draft.keyFrame,
    ));
    var saved = total - fresh.length;
    if (total > 0) onPhotoSaved?.call(saved, total);
    for (var j = 0; j < fresh.length; j++) {
      final photo = draft.bodyPhotos[fresh[j]];
      final id = ids[fresh[j]];
      _inline[photo] = (dogId: dogId, id: id, sent: false);
      await _upload(dogId, id, prepared.jpegs[j]);
      _inline[photo] = (dogId: dogId, id: id, sent: true);
      onPhotoSaved?.call(++saved, total);
    }
    final hero = prepared.hero;
    final kind = draft.details.kind;
    final pinThumb =
        (draft.pinCell != null && kind != null && hero != null) ? mapThumbFromHero(hero) : null;
    await _vouch([hero, pinThumb]);
    final dogRow = {
      'id': dogId,
      ...detailColumns(draft.details),
      if (draft.geohash != null) 'approx_geohash': draft.geohash,
      if (draft.geohash != null && draft.placeSource != null)
        ...columns(placeTrustFields(draft.placeSource!, draft.placeEvidence)),
      'photo_base64': ?hero,
      if (total > 0 && draft.keyFrame != null) ...{
        'key_photo_crop': draft.keyFrame!.toCrop(),
        'key_photo_focus': draft.keyFrame!.toFocus(),
      },
    };
    try {
      await _filtered(() => _db.rpc<void>('register_dog', params: {
        'p_dog': dogRow,
        'p_photos': [
          for (var i = 0; i < total; i++)
            {'id': ids[i], 'type': 'body', 'crop': ?draft.frameOf(i)?.toCrop()},
        ],
        'p_pin': (draft.pinCell != null && kind != null)
            ? {'cell': draft.pinCell, 'thumb': pinThumb}
            : null,
      }).timeout(registerTimeout));
    } on sb.PostgrestException catch (e) {
      // Only a photo the server doesn't have, and only once; anything else
      // (no such dog, a second miss) is Add's error and Add is the retry.
      if (e.code != '23503' || !e.message.contains('was not uploaded') || resent) {
        rethrow;
      }
      // Any photo may be the one it lacks (an early upload swept away under
      // us, ADR-0045, or one sent now or before): every photo goes again,
      // each under the id it had, which replaces it.
      for (var i = 0; i < total; i++) {
        if (draft.uploadedIdOf(i) == null) {
          _inline[draft.bodyPhotos[i]] = (dogId: dogId, id: ids[i], sent: false);
        }
      }
      // The bar doesn't go back to the start while they go again (L1).
      return _register(
          draft.withUploaded(const [], strays: [
            ...draft.strayDraftIds,
            ...draft.uploadedPhotoIds.whereType<String>(),
          ]),
          registeredBy: registeredBy,
          resent: true,
          onPhotoSaved: onPhotoSaved == null
              ? null
              : (n, of) => onPhotoSaved(max(n, saved), of));
    }
    if (draft.strayDraftIds.isNotEmpty) {
      unawaited(_photos
          .remove([for (final id in draft.strayDraftIds) objectName(dogId, id)])
          .then((_) {}, onError: (Object e) => reportFailure('stray drafts', e)));
    }
    for (final id in ids) {
      unawaited(_aiClient.indexPhoto(dogId, id, _canonicalPath(dogId, id)));
    }
    return dogId;
  }

  @override
  String newDraftPhotoId(String dogId) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(20, (_) => chars[r.nextInt(chars.length)]).join();
  }

  @override
  Future<void> uploadDraftPhoto(String dogId, String photoId, Uint8List bytes,
      {required String uploadedBy}) async {
    await _upload(dogId, photoId, await compute(_jpegOf, bytes));
  }

  @override
  Future<void> deleteDraftPhoto(String dogId, String photoId) async {
    // Storage refuses it for an object a registered dog already uses.
    await _photos.remove([objectName(dogId, photoId)]);
  }

  @override
  Future<bool> dogExists(String dogId) async => await getDog(dogId) != null;

  @override
  Future<Dog?> getDog(String id) async {
    final row = await _db.from('dogs').select(readColumns).eq('id', id).maybeSingle();
    return row == null ? null : dog(row);
  }

  static DogPhotoDoc photo(Map<String, dynamic> r) => DogPhotoDoc.fromMap(r['id'] as String, {
        'type': r['type'],
        'uploadedBy': r['uploaded_by'],
        'storagePath': r['storage_path'],
        'createdAt': r['created_at'],
        'crop': r['crop'],
      });

  @override
  Stream<List<DogPhotoDoc>> watchPhotos(String dogId) => watchRead(
        _db,
        'dog_photos',
        () async => [
          for (final r in await _db
              .from('dog_photos')
              .select('id, type, uploaded_by, storage_path, created_at, crop')
              .eq('dog_id', dogId)
              .order('created_at')
              .order('id'))
            photo(r),
        ],
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'dog_id', value: dogId),
        deleteKey: 'id',
        shownKeys: (photos) => photos.map((p) => p.id),
      );

  Future<Map<String, dynamic>?> _pin(String dogId) =>
      _db.from('map_pins').select('cell, kind').eq('dog_id', dogId).maybeSingle();

  /// Moves the pin to [cell] when the dog is on the map with a pin of
  /// [kind]'s precision there and [cell] differs. A changed kind took the pin
  /// off already (the dog's trigger), as a rename renamed it.
  Future<void> _movePin(String dogId, Map<String, dynamic>? pin, DogKind? kind, String cell) async {
    if (pin == null || kind == null || cell.length < kind.pinPrecision) return;
    if (pin['kind'] != kind.name) return;
    final at = cell.substring(0, kind.pinPrecision);
    if (at == pin['cell']) return;
    await _db.from('map_pins').update({'cell': at}).eq('dog_id', dogId);
  }

  @override
  Future<void> updateDetails(String dogId, DogDetails details, {HomePlace? place}) async {
    final pin = await _pin(dogId);
    await _db.from('dogs').update({
      ...detailColumns(details),
      if (place != null) ...columns(place.dogFields()),
    }).eq('id', dogId);
    final kind = details.kind ?? DogKind.parse(pin?['kind']);
    if (place != null && place.cell.length == kind?.pinPrecision) {
      await _movePin(dogId, pin, kind, place.cell);
    }
  }

  @override
  Future<void> fixHome(String dogId, HomePlace? place, {String? areaLabel, String? city}) async {
    if (place == null) {
      await _db.from('dogs').update({
        ...columns(placeTrustFields(PlaceSource.pinned, null)),
        'home_source': HomeSource.checked,
      }).eq('id', dogId);
      return;
    }
    final pin = await _pin(dogId);
    await _db.from('dogs').update({
      ...columns(place.dogFields()),
      if (areaLabel != null) 'area_label': areaLabel.isEmpty ? null : _place(areaLabel),
      if (city != null) 'city': city.isEmpty ? null : _place(city),
    }).eq('id', dogId);
    await _movePin(dogId, pin, DogKind.parse(pin?['kind']), place.cell);
  }

  @override
  Future<void> archiveDog(String dogId) async {
    await _db.from('dogs').update({'status': 'archived'}).eq('id', dogId);
    unawaited(_aiClient.dropFromSearch(dogId));
  }

  @override
  Future<void> restoreDog(String dogId) async {
    await _db.from('dogs').update({'status': 'active'}).eq('id', dogId);
  }

  @override
  Future<bool> deleteDog(String dogId) => _aiClient.deleteDog(dogId);

  /// As on Firebase (sb26): the AI service checks the owner, the minimum and
  /// the key photo, then drops the row, its Storage object and its vector.
  /// Clients can't delete `dog_photos` rows themselves (migration 1000).
  @override
  Future<void> deletePhoto(String dogId, String photoId) =>
      _aiClient.deletePhoto(dogId, photoId);

  @override
  Stream<List<Dog>> watchMyDogs(String uid) => watchRead(
        _db,
        'dogs',
        () async => (await _db
                .from('dogs')
                .select(readColumns)
                .eq('registered_by', uid)
                .eq('status', 'active')
                .order('created_at', ascending: false)
                .limit(FirestoreDogRepository.maxOwnDogs))
            .map(dog)
            .toList(),
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'registered_by', value: uid),
        deleteKey: 'id',
        shownKeys: (dogs) => dogs.map((d) => d.id),
      );

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => watchRead(
        _db,
        'dogs',
        () async => (await _db
                .from('dogs')
                .select(readColumns)
                .eq('registered_by', uid)
                .eq('status', 'archived')
                .order('archived_at', ascending: false)
                .limit(FirestoreDogRepository.maxOwnDogs))
            .map(dog)
            .toList(),
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'registered_by', value: uid),
        deleteKey: 'id',
        shownKeys: (dogs) => dogs.map((d) => d.id),
      );

  @override
  Future<int> addBodyPhotos(String dogId, List<Uint8List> photos,
      {required String uploadedBy, List<String>? photoIds}) async {
    if (photos.isEmpty) return 0;
    final ids = <String>[];
    var held = 0;
    for (var i = 0; i < photos.length; i++) {
      final id = photoIds?[i] ?? newDraftPhotoId(dogId);
      // A retry of a photo the last try saved (its reply lost): done (L9).
      if (photoIds != null && await _photoSaved(dogId, id)) continue;
      if (await _upload(dogId, id, await compute(_jpegOf, photos[i]))) held++;
      try {
        await _db.rpc<void>('add_dog_photo', params: {
          'p_dog': dogId,
          'p_photo': {'id': id, 'type': 'body'},
        });
      } on sb.PostgrestException catch (e) {
        if (e.code != '23505') rethrow; // already attached: saved
      }
      ids.add(id);
    }
    // Best effort and not waited for, as on Firebase (sb26): the calls never
    // throw, and backfill_embeddings.py catches any that don't land.
    for (final id in ids) {
      unawaited(_aiClient.indexPhoto(dogId, id, _canonicalPath(dogId, id)));
    }
    return held;
  }

  Future<bool> _photoSaved(String dogId, String photoId) async =>
      (await _db
          .from('dog_photos')
          .select('id')
          .eq('id', photoId)
          .eq('dog_id', dogId)
          .maybeSingle()) !=
      null;

  @override
  Future<void> setKeyPhoto(String dogId,
      {required String photoId, required Uint8List photo, required KeyFrame frame}) async {
    final hero = await compute(_heroFor, (photo: photo, frame: frame));
    final heroB64 = hero == null ? null : base64Encode(hero);
    final thumb = heroB64 == null ? null : mapThumbFromHero(heroB64);
    await _vouch([heroB64, thumb]);
    await _filtered(() => _db.from('dogs').update({
          'primary_photo_id': photoId,
          'key_photo_crop': frame.toCrop(),
          'key_photo_focus': frame.toFocus(),
          'photo_base64': ?heroB64,
        }).eq('id', dogId));
    await _db.from('dog_photos').update({'crop': frame.toCrop()}).eq('id', photoId).eq('dog_id', dogId);
    if (thumb != null) {
      await _filtered(() => _db.from('map_pins').update({'thumb': thumb}).eq('dog_id', dogId));
    }
  }

  @override
  Future<void> setPhotoFrame(String dogId, {required String photoId, required KeyFrame frame}) async {
    await _db.from('dog_photos').update({'crop': frame.toCrop()}).eq('id', photoId).eq('dog_id', dogId);
  }
}

/// One photo as the JPEG the bucket takes (≤ 700 KB): the same fitting the
/// Firebase build uses for its inline copies.
Uint8List _jpegOf(Uint8List photo) {
  final fitted = fitForInline(photo);
  if (fitted == null) throw const PhotoTooLargeException();
  return fitted;
}

({List<Uint8List> jpegs, String? hero}) _prepare(
    ({List<Uint8List> photos, Uint8List? key, KeyFrame? frame}) job) {
  final key = job.key;
  final hero = key == null ? null : makeThumbnail(key, frame: job.frame);
  return (jpegs: [for (final p in job.photos) _jpegOf(p)], hero: hero == null ? null : base64Encode(hero));
}

Uint8List? _heroFor(({Uint8List photo, KeyFrame frame}) job) => makeThumbnail(job.photo, frame: job.frame);
