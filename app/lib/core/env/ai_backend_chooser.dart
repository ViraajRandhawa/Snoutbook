import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'pi_http_client.dart';

/// Which AI service a request goes to (ADR-0032 § (b)).
enum AiBackend { primary, fallback }

/// Remembers whether the primary AI service (the Pi on berry) is answering, so
/// that each scan doesn't pay the Pi's timeout once it is known to be down.
///
/// Only the *down* state is remembered; while the Pi answers, every request
/// tries it first, and the first failure flips the choice to the fallback
/// (Modal) for [downFor], or for the Pi's own `Retry-After` when it sheds or
/// drains with a 503. After that the Pi is tried again.
class AiBackendChooser {
  AiBackendChooser({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// How long a failed Pi stays skipped when it gave no `Retry-After`.
  static const downFor = Duration(seconds: 60);

  /// Bounds on a `Retry-After` from the Pi: a sub-second value would make every
  /// scan pay a probe again, and a huge one would strand an app on Modal.
  static const minDown = Duration(seconds: 10);
  static const maxDown = Duration(minutes: 5);

  DateTime? _downUntil;

  /// The backend the next request should try first.
  AiBackend get current {
    final until = _downUntil;
    if (until != null && _clock().isBefore(until)) return AiBackend.fallback;
    return AiBackend.primary;
  }

  void markUp() => _downUntil = null;

  void markDown({Duration? retryAfter}) {
    var d = retryAfter ?? downFor;
    if (d < minDown) d = minDown;
    if (d > maxDown) d = maxDown;
    _downUntil = _clock().add(d);
  }

  /// A Pi answer that sends the request to the fallback: any 5xx, which
  /// includes its deliberate `503 SERVER_BUSY` / `DRAINING`. Every 4xx is a
  /// real answer (422 no dog, 401 refresh against the same backend, 403/404
  /// final), so it is never retried elsewhere.
  static bool fallsBack(int statusCode) => statusCode >= 500;

  /// Parses `Retry-After` in seconds (the only form the service sends).
  static Duration? retryAfterOf(Map<String, String> headers) {
    final v = int.tryParse((headers['retry-after'] ?? '').trim());
    return v == null || v < 0 ? null : Duration(seconds: v);
  }
}

/// An [http.Client] that sends requests addressed to [primaryBase] to the Pi
/// first and to [fallbackBase] (Modal) when the Pi fails: a connection error, a
/// timeout, or a 5xx (ADR-0032 § (b)). Requests to any other URL pass through
/// untouched, and so does everything when no fallback is configured.
///
/// The Pi gets a 2 s connect timeout ([newPiHttpClient]) and a total timeout
/// from [timeoutFor], set from the measured Pi latency (p95 3.4 s per scan, one
/// more scan queued ahead at most). The fallback keeps the plain client and the
/// warming backoffs `AiClient` already applies to Modal's cold starts, with a
/// total timeout of its own from [fallbackTimeoutFor], so a Modal request that
/// never answers can't hold Add or a scan forever (H2).
class AiFailoverClient extends http.BaseClient {
  AiFailoverClient({
    required this.primaryBase,
    required this.fallbackBase,
    required this._chooser,
    http.Client? primaryClient,
    http.Client? fallbackClient,
    this._timeoutFor = AiFailoverClient.timeoutFor,
    this._fallbackTimeoutFor = AiFailoverClient.fallbackTimeoutFor,
  })  : _primary = primaryClient ?? newPiHttpClient(piConnectTimeout),
        _fallback = fallbackClient ?? http.Client();

  final String primaryBase;
  final String fallbackBase;
  final AiBackendChooser _chooser;
  final http.Client _primary;
  final http.Client _fallback;
  final Duration Function(http.BaseRequest request) _timeoutFor;
  final Duration Function(http.BaseRequest request) _fallbackTimeoutFor;

  static const piConnectTimeout = Duration(seconds: 2);

  /// `warmUp()`'s health ping: short, since it only decides where to send the
  /// scan that follows. 3 s, not 1.5: a first request pays DNS and TLS over a
  /// phone network, and a missed ping sends the scans to the slower Modal (M19).
  static const healthTimeout = Duration(seconds: 3);

  /// One scan on the Pi: p95 3.4 s measured, and the service lets at most one
  /// more wait ahead, so 2 × p95 plus a margin.
  static const scanTimeout = Duration(seconds: 8);

  /// Breed estimates send several photos and index calls are writes the Pi
  /// queues behind a scan; ADR-0032 caps every Pi timeout at 10 s.
  static const otherTimeout = Duration(seconds: 10);

  static Duration timeoutFor(http.BaseRequest request) {
    final path = request.url.path;
    if (path.endsWith('/v1/healthz')) return healthTimeout;
    if (path.endsWith('/v1/analyze')) return scanTimeout;
    if (isPhotoUpload(request)) return photoTimeout;
    return otherTimeout;
  }

  /// A write the Pi may already have committed when its reply is lost:
  /// `POST /v1/meets` and `POST /v1/meets/undo`. Sending one to Modal after a
  /// timeout would get `meet: null` ("met before") or `undone: false` and the
  /// user would lose the slip or be told the undo failed, so it falls
  /// back only when the Pi certainly did nothing: a connection error, or the
  /// Pi's 503, which it gives before it starts any work. Index writes are
  /// idempotent and `PUT /v1/board/me` sets a flag, so both fall back as usual.
  static bool isUnsafeToRepeat(http.BaseRequest request) =>
      request.method == 'POST' &&
      (request.url.path.endsWith('/v1/meets') ||
          request.url.path.endsWith('/v1/meets/undo'));

  /// Dog and profile photo uploads (ADR-0052): up to 700 KB on a phone
  /// network, then the explicit-photo filter, so the Pi gets longer than its
  /// usual cap. They fall back to Modal, which has the same filter and storage
  /// since sb34 (ADR-0053), on a connection error or a 5xx, but not on a
  /// timeout: 45 s is more often the phone's slow upload than the Pi, and the
  /// Pi may still be storing it (two avatar writes at once can delete each
  /// other's file). Nor on `UPLOADS_UNAVAILABLE` (the storage cap), which
  /// Modal would give too. Deleting a photo is not an upload.
  static bool isPhotoUpload(http.BaseRequest request) {
    final path = request.url.path;
    return request.method != 'DELETE' &&
        (RegExp(r'/v1/dogs/[^/]+/photos/[^/]+$').hasMatch(path) ||
            path.endsWith('/v1/images/check') ||
            path.endsWith('/v1/me/avatar'));
  }

  static const photoTimeout = Duration(seconds: 45);

  /// Modal's limits (H2): a photo gets what it gets on the Pi; anything else
  /// 60 s, room for a cold start that holds the request while the container
  /// boots and loads the model, and then the work (`AiClient` retries
  /// `WARMING_UP` itself). Only "never answers" is cut off.
  static const fallbackTimeout = Duration(seconds: 60);

  static Duration fallbackTimeoutFor(http.BaseRequest request) =>
      isPhotoUpload(request) ? photoTimeout : fallbackTimeout;

  AiBackend? _lastChoice;

  /// The backend that answered the most recent request (null when it went
  /// to some other URL or no fallback is configured).
  AiBackend? get lastChoice => _lastChoice;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url.toString();
    if (fallbackBase.isEmpty || primaryBase.isEmpty || !url.startsWith(primaryBase)) {
      _lastChoice = null;
      // Only a request that really goes to Modal gets Modal's limit; one to the
      // Pi without a fallback, or to any other URL, passes through untouched.
      final toModal = fallbackBase.isNotEmpty && url.startsWith(fallbackBase);
      final sent = _fallback.send(request);
      return toModal ? sent.timeout(_fallbackTimeoutFor(request)) : sent;
    }
    // A request body is a one-shot stream; keep the bytes so the same request
    // can go to the fallback.
    final body = await request.finalize().toBytes();
    final rest = url.substring(primaryBase.length);

    if (_chooser.current == AiBackend.primary) {
      final once = isUnsafeToRepeat(request);
      final upload = isPhotoUpload(request);
      try {
        var response = await _primary
            .send(_copy(request, Uri.parse(url), body))
            .timeout(_timeoutFor(request));
        if (upload && response.statusCode == 503) {
          final bytes = await response.stream.toBytes();
          response = http.StreamedResponse(Stream.value(bytes), 503,
              contentLength: bytes.length,
              request: response.request,
              headers: response.headers,
              reasonPhrase: response.reasonPhrase);
          if (utf8.decode(bytes, allowMalformed: true).contains('UPLOADS_UNAVAILABLE')) {
            _lastChoice = AiBackend.primary;
            return response;
          }
        }
        if (!AiBackendChooser.fallsBack(response.statusCode)) {
          _chooser.markUp();
          _lastChoice = AiBackend.primary;
          return response;
        }
        _chooser.markDown(retryAfter: AiBackendChooser.retryAfterOf(response.headers));
        if (once && response.statusCode != 503) {
          // A 500 may come after the commit; the caller gets the Pi's answer.
          _lastChoice = AiBackend.primary;
          return response;
        }
        unawaited(response.stream.drain<void>().catchError((Object _) {}));
      } on TimeoutException {
        // Only the total timeout above: a connect timeout arrives as a
        // ClientException. The Pi may still be working on it.
        if (upload) rethrow;
        _chooser.markDown();
        if (once) rethrow;
      } on Exception {
        // Connection refused or reset, DNS, TLS, the 2 s connect timeout or
        // the total one. An Error is a bug, not the Pi being away: it escapes.
        _chooser.markDown();
      }
    }
    _lastChoice = AiBackend.fallback;
    return _fallback
        .send(_copy(request, Uri.parse('$fallbackBase$rest'), body))
        .timeout(_fallbackTimeoutFor(request));
  }

  static http.Request _copy(http.BaseRequest from, Uri url, List<int> body) {
    final to = http.Request(from.method, url)
      ..headers.addAll(from.headers)
      ..followRedirects = from.followRedirects
      ..maxRedirects = from.maxRedirects
      ..persistentConnection = from.persistentConnection;
    if (body.isNotEmpty) to.bodyBytes = body;
    return to;
  }

  @override
  void close() {
    _primary.close();
    _fallback.close();
  }
}
