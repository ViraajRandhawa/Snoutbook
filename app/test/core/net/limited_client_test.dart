import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:pawid/core/net/limited_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/client.dart';
import 'package:pawid/data/supabase/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// A signal that takes the request and never answers (sb47).
class _Dead extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

void main() {
  /// What [ask] ended in after [wait], or null while it still waits.
  /// (testWidgets for its clock.)
  Future<Object?> after(WidgetTester tester, Duration wait,
      Future<Object?> Function() ask) async {
    Object? end;
    unawaited(ask()
        .then<void>((v) => end = v ?? 'done', onError: (Object e) => end = e));
    await tester.pump(wait);
    final then = end;
    await tester.pump(const Duration(minutes: 5)); // no timer left behind
    return then;
  }

  final uri = Uri.parse('https://x.supabase.co/rest/v1/dogs');

  sb.SupabaseClient dead() => sb.SupabaseClient(
        'https://x.supabase.co',
        'anon',
        authOptions: const sb.AuthClientOptions(
            autoRefreshToken: false, authFlowType: sb.AuthFlowType.implicit),
        httpClient: supabaseHttp(_Dead()),
      );

  testWidgets('sign-in on a dead signal says it is the connection (sb47)',
      (tester) async {
    final end = await after(
        tester,
        const Duration(seconds: 25),
        () => SupabaseAuthRepository(dead())
            .signInWithEmail('asha@example.com', 'long-enough'));
    expect(end, isA<AuthFailure>());
    expect((end! as AuthFailure).kind, AuthFailureKind.network);
  });

  // Supabase's client tries a failed read three times more, each as long.
  testWidgets('a list on a dead signal ends after one wait, not four',
      (tester) async {
    final end = await after(tester, const Duration(seconds: 25),
        () => dead().from('dogs').select().then((rows) => rows));
    expect(end, isA<http.ClientException>());
  });

  testWidgets('a read on a dead signal ends', (tester) async {
    final client = LimitedClient(_Dead());
    expect(await after(tester, const Duration(seconds: 19), () => client.get(uri)), isNull);
    expect(await after(tester, const Duration(seconds: 21), () => client.get(uri)),
        isA<NoAnswerException>());
  });

  testWidgets('a photo inside the request gets the time to go up', (tester) async {
    final client = LimitedClient(_Dead());
    Future<Object?> send() => client.post(uri, body: Uint8List(80 * 1024));
    expect(await after(tester, const Duration(seconds: 39), send), isNull);
    expect(await after(tester, const Duration(seconds: 41), send), isA<NoAnswerException>());
  });

  // On the real clock: a cancelled stream answers outside the test's one.
  test('an answer that stops halfway ends, a slow one goes on', () async {
    http.Client answering(Stream<List<int>> body) => LimitedClient(
        MockClient.streaming((_, _) async => http.StreamedResponse(body, 200)),
        limit: const Duration(milliseconds: 500));

    final stuck = StreamController<List<int>>()..add([1]);
    await expectLater(
        answering(stuck.stream).get(uri), throwsA(isA<NoAnswerException>()));

    // Longer than the limit in all, never between two pieces.
    final slow =
        Stream.periodic(const Duration(milliseconds: 200), (i) => [i]).take(4);
    expect((await answering(slow).get(uri)).bodyBytes, hasLength(4));
  });

  /// Real sockets, which the test binding turns off.
  LimitedClient real(Duration limit) => LimitedClient(
      IOClient(HttpOverrides.runWithHttpOverrides(HttpClient.new, _RealHttp())),
      limit: limit);

  // Left running, a Save the person was told had failed could still land, on
  // top of what they saved next.
  test('giving up closes the connection, so nothing lands later', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final hungUp = Completer<void>();
    void over([Object? _]) {
      if (!hungUp.isCompleted) hungUp.complete();
    }

    server.listen((s) => s.listen((_) {}, onDone: over, onError: over));
    final client = real(const Duration(milliseconds: 300));
    addTearDown(client.close);
    await expectLater(
        client.post(Uri.parse('http://127.0.0.1:${server.port}/'), body: 'a'),
        throwsA(isA<NoAnswerException>()));
    await hungUp.future.timeout(const Duration(seconds: 5));
  });

  test('a request goes out as it was made', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((r) async {
      final body = await utf8.decodeStream(r);
      r.response.write('${r.method} ${r.headers.value('x-one')} '
          '${r.headers.contentLength} ${r.headers.contentType?.mimeType} '
          '${body.contains('hello')}');
      await r.response.close();
    });
    final client = real(const Duration(seconds: 5));
    addTearDown(client.close);
    final to = Uri.parse('http://127.0.0.1:${server.port}/');
    expect((await client.patch(to, headers: {'x-one': '1'}, body: 'hello')).body,
        'PATCH 1 5 text/plain true');
    final form = http.MultipartRequest('POST', to)..fields['a'] = 'hello';
    final length = form.contentLength;
    expect(await (await client.send(form)).stream.bytesToString(),
        'POST null $length multipart/form-data true');
  });

  test('a caller who stops its own request still stops it', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((s) => s.listen((_) {}, onError: (_) {}));
    final client = real(const Duration(seconds: 30));
    addTearDown(client.close);
    final stop = Completer<void>();
    final sent = client.send(http.AbortableRequest(
        'GET', Uri.parse('http://127.0.0.1:${server.port}/'),
        abortTrigger: stop.future));
    Timer(const Duration(milliseconds: 200), stop.complete);
    await expectLater(sent.timeout(const Duration(seconds: 5)),
        throwsA(isA<http.RequestAbortedException>()));
  });
}

class _RealHttp extends HttpOverrides {}
