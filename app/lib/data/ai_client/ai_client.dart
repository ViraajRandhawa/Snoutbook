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
    final token = await _authRepository.idToken();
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

    if (response.statusCode != 200) {
      throw AiClientException(
        'AI service returned ${response.statusCode}: ${response.body}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return _toScanResult(body, candidates);
  }

  ScanResult _toScanResult(Map<String, dynamic> body, List<Dog> candidates) {
    final match = body['match'] as Map<String, dynamic>? ?? const {};
    final band = _parseBand(match['band'] as String?);
    final rawCandidates = match['candidates'] as List<dynamic>? ?? const [];

    // Spec: `low` band implies empty/omitted candidates; treated identically
    // here regardless, so a malformed-but-200 response still renders honestly.
    if (band == ScanBand.low || rawCandidates.isEmpty) {
      return ScanResult(outcome: ScanOutcome.noMatch, band: band);
    }

    final top = rawCandidates.first as Map<String, dynamic>;
    final dogId = top['dogId'] as String?;
    final score = (top['score'] as num?)?.toDouble();

    Dog? matchedDog;
    for (final dog in candidates) {
      if (dog.id == dogId) {
        matchedDog = dog;
        break;
      }
    }
    if (matchedDog == null) {
      // The service's top candidate isn't in this device's currently-loaded
      // dog list (e.g. a stale local cache) — render the honest no-match
      // state rather than a card with no dog behind it.
      return ScanResult(outcome: ScanOutcome.noMatch, band: band);
    }

    return ScanResult(
      outcome: band == ScanBand.high
          ? ScanOutcome.match
          : ScanOutcome.uncertain,
      band: band,
      matchedDog: matchedDog,
      score: score,
    );
  }

  ScanBand _parseBand(String? raw) => switch (raw) {
    'high' => ScanBand.high,
    'mid' => ScanBand.mid,
    _ => ScanBand.low,
  };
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
