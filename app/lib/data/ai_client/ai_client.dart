import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/env/app_env.dart';
import '../auth/auth_repository.dart';
import '../dogs/dog.dart';
import '../scan/scan_result.dart';

/// Thrown when the `/v1/analyze` call itself fails (network, non-2xx, missing
/// auth, unconfigured endpoint) — distinct from a well-formed low-confidence
/// result, which is a normal [ScanResult], never an exception.
class AiClientException implements Exception {
  const AiClientException(this.message);

  final String message;

  @override
  String toString() => 'AiClientException($message)';
}

/// Real [ScanController] backing (F-011/T1 slice): calls the deployed AI
/// service's `POST /v1/analyze` ([api-spec.md](../../../../docs/02-architecture/api-spec.md))
/// with the captured photo and the caller's Firebase ID token, and maps the
/// response onto the app's [ScanResult].
///
/// The service owns band policy ([ADR-0010]) and candidate re-ranking; this
/// client never re-derives either, it only renders what comes back.
class AiClient {
  AiClient(this._httpClient, this._envConfig, this._authRepository);

  final http.Client _httpClient;
  final EnvConfig _envConfig;
  final AuthRepository _authRepository;

  /// Cold-start backoff for `503 WARMING_UP` (min-instances=0 means the very
  /// first scan after any idle period hits this) — bounded so a genuinely
  /// broken service still fails within api-spec.md's "≤ 30 s" guidance.
  static const _warmupBackoffs = [
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 8),
  ];

  Future<ScanResult> identify({
    required Uint8List photo,
    required List<Dog> candidates,
    String? geohash,
  }) async {
    if (_envConfig.aiBaseUrl.isEmpty) {
      throw const AiClientException(
        'No AI service configured — build with --dart-define=AI_BASE_URL=...',
      );
    }
    return _send(
      photo: photo,
      candidates: candidates,
      geohash: geohash,
      forceRefreshToken: false,
      warmupAttempt: 0,
    );
  }

  Future<ScanResult> _send({
    required Uint8List photo,
    required List<Dog> candidates,
    required String? geohash,
    required bool forceRefreshToken,
    required int warmupAttempt,
  }) async {
    final token = await _authRepository.idToken(forceRefresh: forceRefreshToken);
    if (token == null) {
      throw const AiClientException('Not signed in.');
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

    final http.StreamedResponse streamed;
    try {
      streamed = await _httpClient.send(request);
    } on Exception catch (e) {
      throw AiClientException('Could not reach the AI service: $e');
    }
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return _toScanResult(body, candidates);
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
        geohash: geohash,
        forceRefreshToken: forceRefreshToken,
        warmupAttempt: warmupAttempt + 1,
      );
    }

    // 401: token may have just expired — refresh and retry once.
    if (response.statusCode == 401 && !forceRefreshToken) {
      return _send(
        photo: photo,
        candidates: candidates,
        geohash: geohash,
        forceRefreshToken: true,
        warmupAttempt: warmupAttempt,
      );
    }

    throw AiClientException(
      'AI service returned ${response.statusCode}'
      '${error != null ? ': ${error.code} — ${error.message}' : ''}',
    );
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

  /// Registration-path indexing (F-010, api-spec.md `POST
  /// /v1/dogs/{dogId}/photos/{photoId}/index`): tells the AI service to embed
  /// a just-uploaded body/face photo and add it to the live search index.
  ///
  /// Never throws — a dog is still validly registered even if this fails
  /// (cold start, network blip, transient AI-service error); the search
  /// index is a best-effort accelerant, not part of registration's atomicity
  /// guarantee. `ai-service/scripts/backfill_embeddings.py` is the safety net
  /// for anything that doesn't land here.
  Future<void> indexPhoto(
    String dogId,
    String photoId,
    String storagePath, {
    int warmupAttempt = 0,
  }) async {
    if (_envConfig.aiBaseUrl.isEmpty) return;
    final token = await _authRepository.idToken();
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
      await indexPhoto(dogId, photoId, storagePath, warmupAttempt: warmupAttempt + 1);
    }
    // Any other non-2xx (quality-gate rejection, auth hiccup, ...) is
    // swallowed by design — see the doc comment above.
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

  ScanResult _toScanResult(Map<String, dynamic> body, List<Dog> candidates) {
    final match = body['match'] as Map<String, dynamic>? ?? const {};
    final band = _parseBand(match['band'] as String?);
    final rawCandidates = match['candidates'] as List<dynamic>? ?? const [];

    final byId = {for (final dog in candidates) dog.id: dog};

    // Walk the candidates in rank order and take the best one this device can
    // actually render. Only the top candidate used to be considered, so a dog
    // missing from a stale local list collapsed the whole scan to "no match"
    // even when the service's #2 was right here — ADR-0020's "always show the
    // closest dog we can" starts with not discarding one we already have.
    for (final raw in rawCandidates) {
      final candidate = raw as Map<String, dynamic>;
      final dog = byId[candidate['dogId'] as String?];
      if (dog == null) continue;
      return ScanResult(
        outcome: switch (band) {
          ScanBand.high => ScanOutcome.match,
          ScanBand.mid => ScanOutcome.uncertain,
          ScanBand.low => ScanOutcome.weak,
        },
        band: band,
        matchedDog: dog,
        score: (candidate['score'] as num?)?.toDouble(),
        // Absent from the payload when the service had no location to compare on
        // either side — stays null, which the UI reads as "unknown", not "no".
        nearby: candidate['nearby'] as bool?,
      );
    }

    // Nobody to show: an empty gallery (nothing registered yet), or every
    // candidate the service ranked is absent from this device's dog list.
    return ScanResult(outcome: ScanOutcome.noMatch, band: band);
  }

  ScanBand _parseBand(String? raw) => switch (raw) {
    'high' => ScanBand.high,
    'mid' => ScanBand.mid,
    _ => ScanBand.low,
  };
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
final aiClientProvider = Provider<AiClient>((ref) {
  return AiClient(
    http.Client(),
    ref.watch(envConfigProvider),
    ref.watch(authRepositoryProvider),
  );
});
