import 'dart:async';

import 'package:http/http.dart' as http;

/// No answer within the limit of a [LimitedClient]. An aborted request to
/// Supabase's client, which doesn't try those again: its three retries of a
/// read would each wait the whole limit.
class NoAnswerException extends http.RequestAbortedException {
  NoAnswerException([super.url]);

  @override
  String toString() => 'NoAnswerException, uri=$uri';
}

/// Gives up on a request the network swallowed.
///
/// Dart's client waits as long as the phone does, which on a dead signal is
/// minutes, or for ever: Sign in, Save and Post spun with no word and no way
/// to try again. Ends with [NoAnswerException], a [http.ClientException] like
/// any lost connection.
class LimitedClient extends http.BaseClient {
  LimitedClient(this._inner, {this.limit = const Duration(seconds: 20)});

  final http.Client _inner;

  /// The wait for the answer to start, and for each next piece of it. A slow
  /// answer that keeps coming is never cut off.
  final Duration limit;

  /// The slowest uplink a request is given time for: a dog's key photo goes
  /// inside a request, and on a weak signal takes longer than [limit].
  static const _bytesPerSecond = 4 * 1024;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final upload =
        Duration(seconds: (request.contentLength ?? 0) ~/ _bytesPerSecond);
    final r = await _inner.send(request).timeout(limit + upload,
        onTimeout: () => throw NoAnswerException(request.url));
    return http.StreamedResponse(
      r.stream.timeout(limit, onTimeout: (sink) {
        sink
          ..addError(NoAnswerException(request.url))
          ..close();
      }),
      r.statusCode,
      contentLength: r.contentLength,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
