import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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
}
