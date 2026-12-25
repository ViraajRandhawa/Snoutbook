import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/env/ai_backend_chooser.dart';
import '../../core/env/app_env.dart';
import '../auth/auth_repository.dart';
import '../dogs/dog.dart';
import '../scan/scan_result.dart';

/// Reads one dog by id; null when it doesn't exist or can't be read.
typedef DogLookup = Future<Dog?> Function(String dogId);

/// Thrown when the `/v1/analyze` call itself fails (network, non-2xx, missing
/// auth, unconfigured endpoint) — distinct from a well-formed low-confidence
/// result, which is a normal [ScanResult], never an exception.
class AiClientException implements Exception {
  const AiClientException(this.message, {this.network = false});

  final String message;

  /// The request never got an answer: offline, a dropped connection, or a
  /// token that couldn't be renewed for want of one.
  final bool network;

  @override
  String toString() => 'AiClientException($message)';
}

/// Too many scans (429). [message] is the service's own sentence: only it
/// knows whether a minute or a day is meant.
class ScanLimitException extends AiClientException {
  const ScanLimitException(super.message);
}

/// Why the AI service kept a photo the owner asked to remove (409, sb26).
enum PhotoKeptReason {
  /// The dog is at the minimum (`kMinDogPhotos`).
  tooFewPhotos,

  /// It is the key photo: another must be made the key first.
  keyPhoto,
}

/// A photo delete the service refused on purpose (409). The app checks both
/// before it asks, so this means another phone changed the dog meanwhile.
class PhotoKeptException extends AiClientException {
  const PhotoKeptException(this.reason) : super('Photo kept');

  final PhotoKeptReason reason;

  @override
  String toString() => 'PhotoKeptException(${reason.name})';
}

/// A round-7 scan's photo failed the service's quality gate (no dog, too
/// small, too blurry): what the phone's own check would have said, from the
/// server. Android has no on-device check, so this is its only one (M14).
class PhotoRejected implements Exception {
  const PhotoRejected(this.reason);

  final RejectionReason reason;

  @override
  String toString() => 'PhotoRejected(${reason.name})';
}

/// The explicit-photo filter refused a photo (ADR-0052, `PHOTO_NOT_ALLOWED`),
/// or a write named one the filter never passed (Postgres P0451 / P0452). The
/// message is the app's own copy, shown as it is.
class PhotoNotAllowedException extends AiClientException {
  const PhotoNotAllowedException()
      : super("This photo can't be used on Snoutbook. Please choose another "
            'photo of the dog.');

  const PhotoNotAllowedException._(super.message);

  @override
  String toString() => message;
}

/// The photo meant as the key photo is waiting for review (Postgres P0451):
/// it stays, but another photo has to be the key photo (H3).
class KeyPhotoInReviewException extends PhotoNotAllowedException {
  const KeyPhotoInReviewException()
      : super._('This photo is waiting for a quick review, so it can’t be '
            'the key photo yet. Make another photo the key photo.');
}

/// Real [ScanController] backing (F-011/T1 slice): calls the deployed AI
/// service's `POST /v1/analyze` ([api-spec.md](../../../../docs/02-architecture/api-spec.md))
/// with the captured photo and the caller's Firebase ID token, and maps the
/// response onto the app's [ScanResult].
///
/// The service owns band policy ([ADR-0010]) and candidate re-ranking; this
/// client never re-derives either, it only renders what comes back.
/// Where a scan's photo came from. Only a camera scan can record a meet on the
/// pack board (ADR-0031).
enum ScanSource { camera, gallery }

class AiClient {
  /// [_clock] is for tests of the warm-up throttle.
  AiClient(
    this._httpClient,
    this._envConfig,
    this._authRepository, [
    this._clock = DateTime.now,
  ]);

  final http.Client _httpClient;
  final EnvConfig _envConfig;
  final AuthRepository _authRepository;
  final DateTime Function() _clock;

  /// The access token, or null when signed out. An expired one that could not
  /// be renewed offline is a connection problem, not a sign-out (H9).
  Future<String?> _token({bool forceRefresh = false}) async {
    try {
      return await _authRepository.idToken(forceRefresh: forceRefresh);
    } on AuthFailure catch (e) {
      if (e.kind != AuthFailureKind.network) rethrow;
      throw const AiClientException(
        'Sorry, we couldn’t connect. Check your connection and try again.',
        network: true,
      );
    }
  }

  /// Sends the request [build] makes with the person's token. A 401 (the
  /// token may have just expired) gets one retry with a fresh token, as scans
  /// do (M18). The service refuses a 401 before doing anything, so the retry
  /// can't do anything twice. If no fresh token comes, the 401 is the answer.
  Future<http.Response> _authed(
      http.BaseRequest Function(String token) build) async {
    final token = await _token();
    if (token == null) throw const AiClientException('Not signed in');
    final first = await _sendWith(build(token));
    if (first.statusCode != 401) return first;
    final String? fresh;
    try {
      fresh = await _token(forceRefresh: true);
    } on Object {
      return first;
    }
    if (fresh == null) return first;
    return _sendWith(build(fresh));
  }

  Future<http.Response> _sendWith(http.BaseRequest request) async {
    try {
      return await http.Response.fromStream(await _httpClient.send(request));
    } on Exception catch (e) {
      throw AiClientException('Network error: $e', network: true);
    }
  }

  /// A DELETE of [uri] through [_authed].
  Future<http.Response> _authedDelete(Uri uri) => _authed((token) =>
      http.Request('DELETE', uri)..headers['Authorization'] = 'Bearer $token');

  /// [_token] for the best-effort calls, which give up quietly.
  Future<String?> _quietToken() async {
    try {
      return await _authRepository.idToken();
    } on AuthFailure {
      return null;
    }
  }

  /// The service sleeps after ~2 idle minutes on Modal (ADR-0024) and a cold
  /// start measured 15.5 s from the home server; most of that can pass while
  /// the person is still framing the photo.
  static const warmUpInterval = Duration(seconds: 90);
  DateTime? _lastWarmUp;

  /// Fire-and-forget `GET /v1/healthz` so the service is waking while the
  /// person frames the photo. At most once per [warmUpInterval]; never throws,
  /// never blocks, and needs no sign-in (healthz is unauthenticated).
  void warmUp() {
    if (_envConfig.aiBaseUrl.isEmpty) return;
    final now = _clock();
    final last = _lastWarmUp;
    if (last != null && now.difference(last) < warmUpInterval) return;
    _lastWarmUp = now;
    unawaited(
      _httpClient
          .get(Uri.parse('${_envConfig.aiBaseUrl}/v1/healthz'))
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// Cold-start backoff for `503 WARMING_UP` (min-instances=0 means the very
  /// first scan after any idle period hits this) — bounded so a genuinely
  /// broken service still fails within api-spec.md's "≤ 30 s" guidance.
  static const _warmupBackoffs = [
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 8),
  ];

  /// Before a meet that got no answer is sent again.
  static const _meetRetryDelay = Duration(seconds: 1);

  /// [candidates] is the device's list of dogs, used first to show a ranked
  /// dog. [lookup] fetches a ranked dog that list doesn't hold: the list is
  /// capped (`maxWatchedDogs`), while the service ranks every active dog, so
  /// without it an older dog the service ranked first was skipped and the
  /// next one shown in its place (BUG-040).
  Future<ScanResult> identify({
    required Uint8List photo,
    required List<Dog> candidates,
    DogLookup? lookup,
    String? geohash,
    String? clientDetection,
    ScanSource source = ScanSource.camera,
  }) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException(
        'No AI service configured — build with --dart-define=AI_BASE_URL=...',
      );
    }
    return _send(
      photo: photo,
      candidates: candidates,
      lookup: lookup,
      geohash: geohash,
      clientDetection: clientDetection,
      source: source,
      forceRefreshToken: false,
      warmupAttempt: 0,
    );
  }

  Future<ScanResult> _send({
    required Uint8List photo,
    required List<Dog> candidates,
    DogLookup? lookup,
    required String? geohash,
    String? clientDetection,
    ScanSource source = ScanSource.camera,
    required bool forceRefreshToken,
    required int warmupAttempt,
  }) async {
    final token = await _token(forceRefresh: forceRefreshToken);
    if (token == null) {
      throw const AiClientException(
        'You’re signed out. Sign in and try again.',
      );
    }

    final uri = Uri.parse('${_envConfig.aiBaseUrl}/v1/analyze');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $token'
      ..files.add(
        http.MultipartFile.fromBytes('image', photo, filename: 'scan.jpg'),
      );
    if (geohash != null) {
      request.fields['geohash'] = geohash;
    }
    // The phone already found the dog and [photo] is a crop around it
    // (ADR-0025, lib/core/images/dog_crop.dart). Old services ignore the field.
    if (clientDetection != null) {
      request.fields['clientDetection'] = clientDetection;
    }
    // Only a camera scan can record a meet on the pack board (ADR-0031): a
    // gallery photo shows the dog but earns nothing. An absent field counts as
    // camera, so the app always says which it is.
    request.fields['source'] = source.name;
    // The person picks the dog (ADR-0038): also send every dog of the area,
    // and record no meet before the pick. Old services ignore the field.
    request.fields['pick'] = '1';

    final http.StreamedResponse streamed;
    try {
      streamed = await _httpClient.send(request);
    } on Exception catch (e) {
      throw AiClientException(
        'Sorry, we couldn’t connect. Check your connection and try again. '
        '(${e.runtimeType})',
        network: true,
      );
    }
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode == 200) {
      // Guarded (BUG-022): a truncated or malformed 200 body used to throw
      // `FormatException` out of `jsonDecode` and surface as the generic
      // "Something went wrong", which is the same thing the user sees for a
      // dead network — indistinguishable in the field, and misleading.
      final Map<String, dynamic> body;
      try {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      } on Object {
        throw const AiClientException(
          'Sorry, we got a reply we couldn’t read. Try again.',
        );
      }
      return _toScanResult(body, await _withRanked(body, candidates, lookup));
    }

    final error = _tryParseError(response.body);

    // 422: the quality gate honestly rejecting the photo — a normal result,
    // not a failure (api-spec.md § error envelope).
    if (response.statusCode == 422) {
      return ScanResult(
        outcome: ScanOutcome.rejected,
        rejectionReason: _mapRejectionReason(error),
      );
    }

    // 503: cold start. Retry with bounded backoff before giving up.
    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return _send(
        photo: photo,
        candidates: candidates,
        lookup: lookup,
        geohash: geohash,
        clientDetection: clientDetection,
        source: source,
        forceRefreshToken: forceRefreshToken,
        warmupAttempt: warmupAttempt + 1,
      );
    }

    // 401: token may have just expired — refresh and retry once.
    if (response.statusCode == 401 && !forceRefreshToken) {
      return _send(
        photo: photo,
        candidates: candidates,
        lookup: lookup,
        geohash: geohash,
        clientDetection: clientDetection,
        source: source,
        forceRefreshToken: true,
        warmupAttempt: warmupAttempt,
      );
    }

    _throwIfLimited(response);
    throw AiClientException(
      'Sorry, something went wrong on our side (${response.statusCode}'
      '${error != null ? ' ${error.code}' : ''}). Try again in a minute.',
    );
  }

  /// The label-only scan of round 7 (`pick=2`): no ranking, no scores, no
  /// guess. The service keeps the crop under a receipt so a pick can teach
  /// Snoutbook later; the person never sees anything it computes. Returns the
  /// ticket, or null when the service wrote none (is down, too slow, or
  /// refused the photo for another reason). Throws [PhotoRejected] only when
  /// the gate finds no dog or too poor a photo (422 NO_DOG_DETECTED,
  /// LOW_QUALITY), and [ScanLimitException] over a limit; nothing else throws:
  /// a pick without a ticket is still a pick.
  Future<ConfirmationTicket?> labelTicket({
    required Uint8List photo,
    String? geohash,
    String? clientDetection,
    ScanSource source = ScanSource.camera,
    bool forceRefreshToken = false,
    int warmupAttempt = 0,
  }) async {
    if (_envConfig.aiBaseUrl.isEmpty) return null;
    try {
      final token = await _token(forceRefresh: forceRefreshToken);
      if (token == null) return null;
      final request = http.MultipartRequest(
          'POST', Uri.parse('${_envConfig.aiBaseUrl}/v1/analyze'))
        ..headers['Authorization'] = 'Bearer $token'
        ..files.add(
            http.MultipartFile.fromBytes('image', photo, filename: 'scan.jpg'))
        ..fields['source'] = source.name
        ..fields['pick'] = '2';
      // Only ever the ~4.9 km cell: the service gets nothing finer.
      if (geohash != null && geohash.length >= 5) {
        request.fields['geohash'] = geohash.substring(0, 5);
      }
      if (clientDetection != null) {
        request.fields['clientDetection'] = clientDetection;
      }
      final response =
          await http.Response.fromStream(await _httpClient.send(request));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        return body is Map<String, dynamic> ? _ticket(body) : null;
      }
      if (response.statusCode == 422) {
        final error = _tryParseError(response.body);
        if (error?.code == 'NO_DOG_DETECTED' || error?.code == 'LOW_QUALITY') {
          throw PhotoRejected(_mapRejectionReason(error));
        }
      }
      if (response.statusCode == 503 &&
          warmupAttempt < _warmupBackoffs.length) {
        await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
        return labelTicket(
          photo: photo,
          geohash: geohash,
          clientDetection: clientDetection,
          source: source,
          forceRefreshToken: forceRefreshToken,
          warmupAttempt: warmupAttempt + 1,
        );
      }
      if (response.statusCode == 401 && !forceRefreshToken) {
        return labelTicket(
          photo: photo,
          geohash: geohash,
          clientDetection: clientDetection,
          source: source,
          forceRefreshToken: true,
          warmupAttempt: warmupAttempt,
        );
      }
      _throwIfLimited(response);
      return null;
    } on PhotoRejected {
      rethrow;
    } on ScanLimitException {
      rethrow;
    } on Object {
      return null;
    }
  }

  void _throwIfLimited(http.Response response) {
    if (response.statusCode != 429) return;
    final error = _tryParseError(response.body);
    if (error?.code == 'RATE_LIMITED' && error!.message.isNotEmpty) {
      throw ScanLimitException(error.message);
    }
  }

  _AiError? _tryParseError(String body) {
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final error = decoded['error'] as Map<String, dynamic>?;
      if (error == null) return null;
      return _AiError(
        code: error['code'] as String? ?? 'UNKNOWN',
        message: error['message'] as String? ?? '',
        detail: error['detail'] as Map<String, dynamic>?,
      );
    } on FormatException {
      return null;
    }
  }

  /// Registration-path breed estimate (F-009, api-spec.md `POST /v1/breed`):
  /// sends every photo the registrant has captured so far and gets back one
  /// aggregated "looks mostly…" guess to pre-fill the breed field with.
  ///
  /// Returns null rather than throwing on *any* failure — no service
  /// configured, offline, cold start, all photos rejected by the quality gate.
  /// A breed suggestion is a convenience on a form the person can fill in
  /// themselves; nothing about registration may depend on it, and a registrant
  /// standing on a street with bad signal must not be shown an error about a
  /// field they were about to type anyway.
  Future<BreedSuggestion?> suggestBreed(List<Uint8List> photos) async {
    if (_envConfig.aiBaseUrl.isEmpty || photos.isEmpty) return null;
    final token = await _quietToken();
    if (token == null) return null;

    final uri = Uri.parse('${_envConfig.aiBaseUrl}/v1/breed');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $token';
    for (var i = 0; i < photos.length; i++) {
      request.files.add(
        http.MultipartFile.fromBytes('images', photos[i], filename: 'dog$i.jpg'),
      );
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _httpClient.send(request));
    } on Exception {
      return null;
    }
    if (response.statusCode != 200) return null;

    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final breed = body['breed'] as Map<String, dynamic>?;
      final top = (breed?['top'] as List<dynamic>?) ?? const [];
      if (top.isEmpty) return null;
      final first = top.first as Map<String, dynamic>;
      final label = first['label'] as String?;
      if (label == null) return null;
      return BreedSuggestion(
        label: label,
        confidence: (first['confidence'] as num?)?.toDouble() ?? 0,
        indieOrMix: breed?['indieOrMix'] as bool? ?? false,
        photosUsed: (body['photosUsed'] as num?)?.toInt() ?? 0,
        photosRejected: (body['photosRejected'] as num?)?.toInt() ?? 0,
      );
    } on Object {
      // A malformed body is the service's problem, not the registrant's.
      return null;
    }
  }

  /// Registration-path indexing (F-010, api-spec.md `POST
  /// /v1/dogs/{dogId}/photos/{photoId}/index`): tells the AI service to embed
  /// a just-uploaded body/face photo and add it to the live search index.
  ///
  /// Never throws — a dog is still validly registered even if this fails
  /// (cold start, network blip, transient AI-service error); the search
  /// index is a best-effort accelerant, not part of registration's atomicity
  /// guarantee. `ai-service/scripts/backfill_embeddings.py` is the safety net
  /// for anything that doesn't land here.
  ///
  /// The service allows 30 requests a minute per person, and a big Add (its
  /// uploads, then one index per photo) can pass that (M10): index calls go
  /// one at a time, and one told 429 waits [indexPause] and tries again, so
  /// the photos still reach search.
  Future<void> indexPhoto(String dogId, String photoId, String storagePath) {
    final run = _indexLine.then((_) => _index(dogId, photoId, storagePath));
    _indexLine = run.catchError((Object _) {});
    return run;
  }

  Future<void> _indexLine = Future<void>.value();

  /// The wait after a 429 on an index call, by how many it has had; null
  /// gives up (the backfill picks the photo up). The service's window is a
  /// minute.
  @visibleForTesting
  Duration? Function(int limited) indexPause = (limited) =>
      limited < 3 ? Duration(seconds: 20 * (limited + 1)) : null;

  Future<void> _index(
    String dogId,
    String photoId,
    String storagePath, {
    int warmupAttempt = 0,
    int limited = 0,
  }) async {
    if (_envConfig.aiBaseUrl.isEmpty) return;
    final token = await _quietToken();
    if (token == null) return;

    final uri =
        Uri.parse('${_envConfig.aiBaseUrl}/v1/dogs/$dogId/photos/$photoId/index');
    final http.Response response;
    try {
      response = await _httpClient.post(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'storagePath': storagePath}),
      );
    } on Exception {
      return;
    }

    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      await _index(dogId, photoId, storagePath,
          warmupAttempt: warmupAttempt + 1, limited: limited);
    } else if (response.statusCode == 429) {
      final pause = indexPause(limited);
      if (pause == null) return;
      await Future<void>.delayed(pause);
      await _index(dogId, photoId, storagePath,
          warmupAttempt: warmupAttempt, limited: limited + 1);
    }
    // Any other non-2xx (quality-gate rejection, auth hiccup, ...) is
    // swallowed by design — see the doc comment above.
  }

  /// Archive: take the dog out of search on the container that answers,
  /// at once (Snoutbook 7's `DELETE /v1/dogs/{dogId}/index`, ADR-0029).
  /// Best effort and silent, like [indexPhoto]: the other containers drop an
  /// archived dog on their next reconcile (<= 120 s) on their own, and a cold
  /// one never loads it.
  Future<void> dropFromSearch(String dogId) async {
    if (_envConfig.aiBaseUrl.isEmpty) return;
    final token = await _quietToken();
    if (token == null) return;
    try {
      await _httpClient.delete(
        Uri.parse('${_envConfig.aiBaseUrl}/v1/dogs/$dogId/index'),
        headers: {'Authorization': 'Bearer $token'},
      );
    } on Exception {
      return;
    }
  }

  /// "Delete for good" (ADR-0030, api-spec.md `DELETE /v1/dogs/{dogId}`).
  /// Only the AI service can delete a dog: it takes the dog out of the search
  /// index and erases it, its photos, comments and map pin. Returns true when
  /// an open report holds part of it back for review (the dog is hidden all
  /// the same). A 404 means already gone (a retry after a lost reply), which
  /// is success. Throws [AiClientException] on anything else: unlike
  /// [indexPhoto], a delete the owner asked for must not fail silently.
  Future<bool> deleteDog(String dogId, {int warmupAttempt = 0}) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException('AI service not configured');
    }
    final response = await _authedDelete(
        Uri.parse('${_envConfig.aiBaseUrl}/v1/dogs/$dogId'));

    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return deleteDog(dogId, warmupAttempt: warmupAttempt + 1);
    }
    if (response.statusCode == 404) return false;
    if (response.statusCode != 200) {
      throw AiClientException('Delete failed (${response.statusCode})');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return body['heldForReview'] == true;
  }

  /// The owner removes one photo of their dog (sb26, api-spec.md
  /// `DELETE /v1/dogs/{dogId}/photos/{photoId}`). Only the AI service can:
  /// it deletes the photo doc, its old Storage object (clients can't write
  /// Storage, #83) and its vector, so scans stop matching it. A 404 means
  /// already gone (a retry after a lost reply), which is success. Throws
  /// [PhotoKeptException] on a 409 (minimum, key photo) and
  /// [AiClientException] on anything else: like [deleteDog], never silent.
  Future<void> deletePhoto(String dogId, String photoId,
      {int warmupAttempt = 0}) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException('AI service not configured');
    }
    final response = await _authedDelete(
        Uri.parse('${_envConfig.aiBaseUrl}/v1/dogs/$dogId/photos/$photoId'));

    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return deletePhoto(dogId, photoId, warmupAttempt: warmupAttempt + 1);
    }
    if (response.statusCode == 200 || response.statusCode == 404) return;
    if (response.statusCode == 409) {
      String? reason;
      try {
        final error = (jsonDecode(response.body) as Map)['error'] as Map;
        reason = (error['detail'] as Map?)?['reason'] as String?;
      } catch (_) {}
      throw PhotoKeptException(reason == 'key_photo'
          ? PhotoKeptReason.keyPhoto
          : PhotoKeptReason.tooFewPhotos);
    }
    throw AiClientException('Delete failed (${response.statusCode})');
  }

  /// Stores one dog photo (ADR-0052, api-spec.md
  /// `PUT /v1/dogs/{dogId}/photos/{photoId}`): only the AI service writes dog
  /// photos, after its explicit-photo filter. Returns true when the photo was kept
  /// for a review before it shows. Throws [PhotoNotAllowedException] when the
  /// filter refuses it and [AiClientException] on anything else.
  Future<bool> uploadPhoto(String dogId, String photoId, Uint8List jpeg,
      {int warmupAttempt = 0}) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException('AI service not configured');
    }
    final response = await _authed((token) => http.Request(
        'PUT', Uri.parse('${_envConfig.aiBaseUrl}/v1/dogs/$dogId/photos/$photoId'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Content-Type'] = 'image/jpeg'
      ..bodyBytes = jpeg);
    final error = _errorOf(response);
    if (response.statusCode == 503 &&
        error?.code == 'WARMING_UP' &&
        warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return uploadPhoto(dogId, photoId, jpeg, warmupAttempt: warmupAttempt + 1);
    }
    if (error?.code == 'PHOTO_NOT_ALLOWED') throw const PhotoNotAllowedException();
    if (response.statusCode != 200) {
      throw AiClientException('Upload failed (${response.statusCode} ${error?.code})');
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['held'] == true;
  }

  /// Sets the caller's profile photo (api-spec.md `PUT /v1/me/avatar`): a
  /// square JPEG, through the same filter as dog photos, but nothing is held.
  /// Returns the new `profiles.avatar_path`. Throws [PhotoNotAllowedException]
  /// when the filter refuses it and [AiClientException] on anything else.
  Future<String> putAvatar(Uint8List jpeg, {int warmupAttempt = 0}) async {
    final response = await _sendBytes('PUT', '/v1/me/avatar', jpeg);
    final error = _errorOf(response);
    if (response.statusCode == 503 &&
        error?.code == 'WARMING_UP' &&
        warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return putAvatar(jpeg, warmupAttempt: warmupAttempt + 1);
    }
    if (error?.code == 'PHOTO_NOT_ALLOWED') throw const PhotoNotAllowedException();
    if (response.statusCode != 200) {
      throw AiClientException('Upload failed (${response.statusCode} ${error?.code})');
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['avatarPath'] as String;
  }

  /// Takes the caller's profile photo away (`DELETE /v1/me/avatar`).
  Future<void> deleteAvatar() async {
    final response = await _sendBytes('DELETE', '/v1/me/avatar', null);
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw AiClientException(
          'Remove failed (${response.statusCode} ${_tryParseError(response.body)?.code})');
    }
  }

  /// Asks berry to revoke the caller's Sign in with Apple tokens with a fresh
  /// [authorizationCode] (api-spec.md `POST /v1/account/apple-revoke`,
  /// guideline 5.1.1(v)). True when Apple confirmed. Throws
  /// [AiClientException] when berry can't be reached or refuses.
  Future<bool> revokeApple(String authorizationCode) async {
    final response = await _sendJson(
        'POST', '/v1/account/apple-revoke', {'authorizationCode': authorizationCode});
    if (response.statusCode != 200) {
      throw AiClientException(
          'Apple revoke failed (${response.statusCode} ${_tryParseError(response.body)?.code})');
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['revoked'] == true;
  }

  Future<http.Response> _sendBytes(String method, String path, Uint8List? jpeg) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException('AI service not configured');
    }
    return _authed((token) {
      final request =
          http.Request(method, Uri.parse('${_envConfig.aiBaseUrl}$path'))
            ..headers['Authorization'] = 'Bearer $token';
      if (jpeg != null) {
        request
          ..headers['Content-Type'] = 'image/jpeg'
          ..bodyBytes = jpeg;
      }
      return request;
    });
  }

  /// A hero or map thumbnail is written inline, so berry checks it first and
  /// vouches for it (ADR-0052, `POST /v1/images/check`); the database refuses
  /// an inline image nobody vouched for. Throws [PhotoNotAllowedException] or
  /// [AiClientException].
  Future<void> checkImages(List<String> base64Images) async {
    if (base64Images.isEmpty) return;
    final response =
        await _sendJson('POST', '/v1/images/check', {'images': base64Images});
    final error = _errorOf(response);
    if (error?.code == 'PHOTO_NOT_ALLOWED') throw const PhotoNotAllowedException();
    if (response.statusCode != 200) {
      throw AiClientException('Check failed (${response.statusCode} ${error?.code})');
    }
  }

  _AiError? _errorOf(http.Response response) =>
      response.statusCode == 200 ? null : _tryParseError(response.body);

  /// "Yes, it's them" on a "Could this be…?" result (ADR-0031, api-spec.md
  /// `POST /v1/meets`). Returns the meet it earned, or null when it earned
  /// nothing (met before, your own dog, or the scan is over ten minutes old).
  /// Throws [AiClientException] when the service can't be reached.
  ///
  /// [scanId] is the scan's `confirmation.scanId`. Once the service reads it
  /// (sb38's #157), the meet answers that scan's offer, so a second scan
  /// can't take the first one's points (M12); until then it is ignored.
  Future<MeetSlip?> confirmMeet(String dogId, [String? scanId]) =>
      _confirmMeet(dogId, scanId, 0);

  Future<MeetSlip?> _confirmMeet(
      String dogId, String? scanId, int warmupAttempt) async {
    final response = await _sendMeet(dogId, scanId);
    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return _confirmMeet(dogId, scanId, warmupAttempt + 1);
    }
    if (response.statusCode != 200) {
      throw AiClientException('Meet failed (${response.statusCode})');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return MeetSlip.fromJson(body['meet']);
  }

  /// A saved pick of round 7 (`POST /v1/meets`): its meet, if any, and how
  /// many other people picked the dog this week. Throws [AiClientException]
  /// when the service can't be reached.
  /// [scanId] as for [confirmMeet].
  Future<PickAnswer> confirmPick(String dogId, [String? scanId]) =>
      _confirmPick(dogId, scanId, 0);

  Future<PickAnswer> _confirmPick(
      String dogId, String? scanId, int warmupAttempt) async {
    final response = await _sendMeet(dogId, scanId);
    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return _confirmPick(dogId, scanId, warmupAttempt + 1);
    }
    if (response.statusCode != 200) {
      throw AiClientException('Pick failed (${response.statusCode})');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return (
      meet: MeetSlip.fromJson(body['meet']),
      dog: DogWeek.fromJson(body['dog']),
    );
  }

  /// `POST /v1/meets`, sent again once when it got no answer: the pick is
  /// already saved, and one dropped request must not cost its points (M12).
  /// It can't count twice: a meet is recorded once per person and dog, and
  /// the offer closes with the first. If only the answer was lost, the second
  /// send says "nothing earned", which is what the person would have seen
  /// without it; the points are kept on the server either way.
  Future<http.Response> _sendMeet(String dogId, String? scanId) async {
    final body = {'dogId': dogId, 'scanId': ?scanId};
    try {
      return await _sendJson('POST', '/v1/meets', body);
    } on AiClientException catch (e) {
      if (!e.network) rethrow;
      await Future<void>.delayed(_meetRetryDelay);
      return _sendJson('POST', '/v1/meets', body);
    }
  }

  /// "Not {name}?" (round 8, `POST /v1/meets/undo`): takes back the caller's
  /// own pick of [scanId], with its meet and points, and opens the scan again.
  /// False when there was nothing to take back (another person's pick, over
  /// ten minutes old, or reviewed already): the pick stands. Throws
  /// [AiClientException] when the service can't be reached.
  Future<bool> undoPick(String scanId, {int warmupAttempt = 0}) async {
    final response =
        await _sendJson('POST', '/v1/meets/undo', {'scanId': scanId});
    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return undoPick(scanId, warmupAttempt: warmupAttempt + 1);
    }
    if (response.statusCode != 200) {
      throw AiClientException('Undo failed (${response.statusCode})');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return body['undone'] == true;
  }

  /// Copies the caller's display name onto their pack-board score again
  /// (`PUT /v1/board/me`; the service ignores the body). Called after the
  /// name changes in Settings.
  Future<void> refreshBoardName({int warmupAttempt = 0}) async {
    final response = await _sendJson('PUT', '/v1/board/me', const {});
    if (response.statusCode == 503 && warmupAttempt < _warmupBackoffs.length) {
      await Future<void>.delayed(_warmupBackoffs[warmupAttempt]);
      return refreshBoardName(warmupAttempt: warmupAttempt + 1);
    }
    if (response.statusCode != 200) {
      throw AiClientException('Name setting failed (${response.statusCode})');
    }
  }

  Future<http.Response> _sendJson(
    String method,
    String path,
    Map<String, Object?> body,
  ) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException('AI service not configured');
    }
    return _authed((token) =>
        http.Request(method, Uri.parse('${_envConfig.aiBaseUrl}$path'))
          ..headers['Authorization'] = 'Bearer $token'
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode(body));
  }

  RejectionReason _mapRejectionReason(_AiError? error) {
    return switch (error?.code) {
      'NO_DOG_DETECTED' => RejectionReason.noDog,
      'LOW_QUALITY' => switch (error?.detail?['reason'] as String?) {
        'too_small' => RejectionReason.tooSmall,
        'too_blurry' => RejectionReason.tooBlurry,
        _ => RejectionReason.unknown,
      },
      _ => RejectionReason.unknown,
    };
  }

  /// [candidates] plus any dog the service ranked that the list doesn't hold,
  /// fetched one by one with [lookup] (BUG-040). Only active dogs are added,
  /// as in the device's list; a dog that can't be read stays out, and the
  /// walk below moves on to the next candidate as before.
  Future<List<Dog>> _withRanked(
      Map<String, dynamic> body, List<Dog> candidates, DogLookup? lookup) async {
    if (lookup == null) return candidates;
    final match = body['match'];
    final ranked = match is Map<String, dynamic> ? match['candidates'] : null;
    if (ranked is! List) return candidates;
    final known = {for (final dog in candidates) dog.id};
    final missing = <String>[
      for (final raw in ranked)
        if (raw is Map<String, dynamic>)
          if (raw['dogId'] case final String id when !known.contains(id)) id,
    ];
    if (missing.isEmpty) return candidates;
    final fetched = await Future.wait(missing.toSet().map((id) async {
      try {
        return await lookup(id);
      } on Object {
        return null;
      }
    }));
    return [
      ...candidates,
      for (final dog in fetched)
        if (dog != null && dog.status == 'active') dog,
    ];
  }

  ScanResult _toScanResult(Map<String, dynamic> body, List<Dog> candidates) {
    final match = body['match'] as Map<String, dynamic>? ?? const {};
    final band = _parseBand(match['band'] as String?);
    final rawCandidates = match['candidates'] as List<dynamic>? ?? const [];

    final byId = {for (final dog in candidates) dog.id: dog};
    final offer = _offer(body, match, band, rawCandidates, byId);

    // Walk the candidates in rank order and take the best one this device can
    // actually render. Only the top candidate used to be considered, so a dog
    // missing from a stale local list collapsed the whole scan to "no match"
    // even when the service's #2 was right here — ADR-0020's "always show the
    // closest dog we can" starts with not discarding one we already have.
    for (var i = 0; i < rawCandidates.length; i++) {
      final candidate = rawCandidates[i] as Map<String, dynamic>;
      final dog = byId[candidate['dogId'] as String?];
      if (dog == null) continue;
      // The band describes the **top-ranked** candidate (ADR-0010: the service
      // decides how strongly we may speak, and it decided about candidate #1).
      // Falling through to #2 and keeping `high` would attach candidate #1's
      // confidence to a different dog — the app asserting "Match found" about
      // an animal the service never claimed. A fall-through therefore asks
      // instead of asserting; showing the dog is ADR-0020, asserting it is not.
      final spokenBand = i == 0
          ? band
          : (band == ScanBand.high ? ScanBand.mid : band);
      final meet = MeetSlip.fromJson(body['meet']);
      return ScanResult(
        offer: offer,
        rank: i,
        breedAgreement: (candidate['breedAgreement'] as num?)?.toDouble(),
        confirmation: _ticket(body),
        // Only for the dog it was earned on (always the top candidate).
        meet: meet != null && meet.dogId == dog.id ? meet : null,
        outcome: switch (spokenBand) {
          ScanBand.high => ScanOutcome.match,
          ScanBand.mid => ScanOutcome.uncertain,
          ScanBand.low => ScanOutcome.weak,
        },
        band: spokenBand,
        matchedDog: dog,
        score: (candidate['score'] as num?)?.toDouble(),
        // Absent from the payload when the service had no location to compare on
        // either side — stays null, which the UI reads as "unknown", not "no".
        nearby: candidate['nearby'] as bool?,
        // The rest of the ranking, for the "a few dogs look like this" view.
        // Same rule as above: only dogs this device can render.
        others: [
          for (final raw
              in rawCandidates.skip(i + 1).cast<Map<String, dynamic>>())
            if (byId[raw['dogId'] as String?] case final other?)
              ScanCandidate(
                dog: other,
                score: (raw['score'] as num?)?.toDouble(),
                nearby: raw['nearby'] as bool?,
                breedAgreement: (raw['breedAgreement'] as num?)?.toDouble(),
              ),
        ],
      );
    }

    // Nobody to show — but for one of two very different reasons, and the UI
    // needs to tell them apart (BUG-016).
    return ScanResult(
      offer: offer,
      outcome: ScanOutcome.noMatch,
      band: band,
      serviceHadCandidates: rawCandidates.isNotEmpty,
    );
  }

  /// The pick part of the answer (ADR-0038), or null from a service that
  /// doesn't know `pick=1` (it sends no `modelId`).
  PickOffer? _offer(
    Map<String, dynamic> body,
    Map<String, dynamic> match,
    ScanBand band,
    List<dynamic> rawCandidates,
    Map<String, Dog> byId,
  ) {
    final modelId = body['modelId'];
    if (modelId is! String || modelId.isEmpty) return null;
    final area = match['areaScores'];
    final top = match['top'];
    return PickOffer(
      area: {
        if (area is List)
          for (final e in area)
            if (e is Map<String, dynamic>)
              if (e['dogId'] case final String id)
                id: (
                  score: (e['score'] as num?)?.toDouble(),
                  breedAgreement: (e['breedAgreement'] as num?)?.toDouble(),
                ),
      },
      areaKnown: area is List,
      areaTruncated: match['areaTruncated'] == true,
      rows: {
        for (final (i, e) in rawCandidates.indexed)
          if (e is Map<String, dynamic>)
            if (e['dogId'] case final String id)
              id: (
                score: (e['score'] as num?)?.toDouble(),
                rank: i,
                breedAgreement: (e['breedAgreement'] as num?)?.toDouble(),
              ),
      },
      candidates: [
        for (final (i, e) in rawCandidates.indexed)
          if (e is Map<String, dynamic>)
            if (byId[e['dogId']] case final dog?)
              ScanCandidate(
                dog: dog,
                score: (e['score'] as num?)?.toDouble(),
                nearby: e['nearby'] as bool?,
                rank: i,
                breedAgreement: (e['breedAgreement'] as num?)?.toDouble(),
              ),
      ],
      band: band,
      topDogId: top is Map<String, dynamic> ? top['dogId'] as String? : null,
      topScore: top is Map<String, dynamic>
          ? (top['score'] as num?)?.toDouble()
          : null,
      modelId: modelId,
      ticket: _ticket(body),
    );
  }

  /// The `confirmation` block (ADR-0036 §2), or null when it is missing or
  /// unreadable: then the app simply doesn't ask.
  ConfirmationTicket? _ticket(Map<String, dynamic> body) {
    final raw = body['confirmation'];
    if (raw is! Map<String, dynamic>) return null;
    final scanId = raw['scanId'];
    final crop = raw['crop'];
    if (scanId is! String || scanId.isEmpty || crop is! String) return null;
    final Uint8List bytes;
    try {
      bytes = base64Decode(crop);
    } on FormatException {
      return null;
    }
    if (bytes.isEmpty) return null;
    final top = (body['breed'] as Map<String, dynamic>?)?['top'];
    return ConfirmationTicket(
      scanId: scanId,
      crop: bytes,
      breedTop3: [
        if (top is List)
          for (final g in top)
            if (g is Map<String, dynamic>)
              {'label': g['label'], 'confidence': g['confidence']},
      ],
      pipelineVersion: body['pipelineVersion'] as String? ?? '',
    );
  }

  ScanBand _parseBand(String? raw) => switch (raw) {
    'high' => ScanBand.high,
    'mid' => ScanBand.mid,
    _ => ScanBand.low,
  };
}

/// What the AI service thinks a dog in the wizard's photos looks like — a
/// suggestion for the registrant's breed field, never a stored fact on its own.
///
/// [photosUsed] and [photosRejected] are carried so the UI can be honest about
/// how much the guess rests on: "from 1 of 4 photos" is a different claim from
/// "from 4 of 4", and the person choosing whether to accept it deserves to know
/// which they are looking at.
class BreedSuggestion {
  const BreedSuggestion({
    required this.label,
    required this.confidence,
    required this.indieOrMix,
    required this.photosUsed,
    required this.photosRejected,
  });

  final String label;
  final double confidence;
  final bool indieOrMix;
  final int photosUsed;
  final int photosRejected;
}

/// Parsed `{ "error": { "code", "message", "detail" } }` envelope
/// (api-spec.md § error envelope; `detail.reason` populated for `LOW_QUALITY`).
class _AiError {
  const _AiError({required this.code, required this.message, this.detail});

  final String code;
  final String message;
  final Map<String, dynamic>? detail;
}

/// Must be overridden in a `ProviderScope` — the real thing needs no override
/// beyond its own dependencies already being overridden (`authRepositoryProvider`
/// in `main()`), but tests should override this directly with a fake to avoid
/// exercising `http` at all.
///
/// With a fallback configured (ADR-0032: the Pi first, Modal when it fails),
/// every request goes through [AiFailoverClient], including `warmUp()`'s
/// health ping, which is what lets a known-down Pi warm Modal instead.
final aiClientProvider = Provider<AiClient>((ref) {
  final env = ref.watch(envConfigProvider);
  final http.Client client = env.aiFallbackUrl.isEmpty
      ? http.Client()
      : AiFailoverClient(
          primaryBase: env.aiBaseUrl,
          fallbackBase: env.aiFallbackUrl,
          chooser: AiBackendChooser(),
        );
  ref.onDispose(client.close);
  return AiClient(client, env, ref.watch(authRepositoryProvider));
});
