// A comment whose answer was lost and that is posted again is one comment
// (sb44): the same text goes again under the same id.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/data/supabase/supabase_comments_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

void main() {
  /// The comments table: id -> body.
  late Map<String, String> rows;
  late bool answerLost;
  late bool limitReached;
  late DateTime now;
  late SupabaseCommentsRepository repo;

  setUp(() {
    rows = {};
    answerLost = false;
    limitReached = false;
    now = DateTime.utc(2026, 12, 24, 10);
    final client = sb.SupabaseClient('https://x.supabase.co', 'anon',
        httpClient: MockClient((req) async {
          http.Response json(int status, Object body) =>
              http.Response(jsonEncode(body), status,
                  request: req, headers: {'content-type': 'application/json'});
          if (req.method == 'GET') {
            final id = req.url.queryParameters['id']!.replaceFirst('eq.', '');
            return json(200, [
              if (rows[id] case final body?) {'body': body},
            ]);
          }
          if (limitReached) {
            return json(400, {'code': 'P0429', 'message': 'daily limit'});
          }
          final sent = jsonDecode(req.body) as Map<String, dynamic>;
          // Without an id the database makes one, as its column default does.
          final id = sent['id'] as String? ?? 'made-${rows.length}';
          if (rows.containsKey(id)) {
            return json(409, {'code': '23505', 'message': 'duplicate key'});
          }
          rows[id] = sent['body'] as String;
          if (answerLost) throw http.ClientException('connection closed');
          return http.Response('', 201, request: req);
        }),
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    addTearDown(client.dispose);
    repo = SupabaseCommentsRepository(client, now: () => now);
  });

  Future<void> post(String body) => repo.postComment(
      dogId: 'dog1', body: body, authorId: 'me', authorName: 'Asha');

  Future<void> lost(String body) async {
    answerLost = true;
    await expectLater(post(body), throwsA(isA<http.ClientException>()));
    answerLost = false;
  }

  test('posted again after a lost answer: one comment', () async {
    await lost('Fed him today');
    await post('Fed him today');
    expect(rows.values, ['Fed him today']);
  });

  test('the saved one was the last of the day: posting it again is not refused',
      () async {
    await lost('Fed him today');
    limitReached = true;
    await post('Fed him today');
    expect(rows.values, ['Fed him today']);
    // One that was never saved is.
    await expectLater(
        post('And again'), throwsA(isA<sb.PostgrestException>()));
  });

  test('deleted after the lost answer: posting it again makes a new one',
      () async {
    await lost('Fed him today');
    rows[rows.keys.single] = '';
    await post('Fed him today');
    expect(rows.values, ['', 'Fed him today']);
  });

  test('the same words later in the day are a new comment', () async {
    await lost('Fed him today');
    now = now.add(const Duration(hours: 3));
    await post('Fed him today');
    expect(rows.values, ['Fed him today', 'Fed him today']);
  });

  test('the same words on purpose are two comments', () async {
    await post('Good boy');
    await post('Good boy');
    expect(rows.values, ['Good boy', 'Good boy']);
  });
}
