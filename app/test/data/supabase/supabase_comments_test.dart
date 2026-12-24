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
  late SupabaseCommentsRepository repo;

  setUp(() {
    rows = {};
    answerLost = false;
    final client = sb.SupabaseClient('https://x.supabase.co', 'anon',
        httpClient: MockClient((req) async {
          final sent = jsonDecode(req.body) as Map<String, dynamic>;
          // Without an id the database makes one, as its column default does.
          final id = sent['id'] as String? ?? 'made-${rows.length}';
          if (rows.containsKey(id)) {
            return http.Response(
                '{"code":"23505","message":"duplicate key value"}', 409,
                request: req, headers: {'content-type': 'application/json'});
          }
          rows[id] = sent['body'] as String;
          if (answerLost) throw http.ClientException('connection closed');
          return http.Response('', 201, request: req);
        }),
        authOptions: const sb.AuthClientOptions(autoRefreshToken: false));
    addTearDown(client.dispose);
    repo = SupabaseCommentsRepository(client);
  });

  Future<void> post(String body) => repo.postComment(
      dogId: 'dog1', body: body, authorId: 'me', authorName: 'Asha');

  test('posted again after a lost answer: one comment', () async {
    answerLost = true;
    await expectLater(post('Fed him today'), throwsA(isA<http.ClientException>()));
    answerLost = false;
    await post('Fed him today');
    expect(rows.values, ['Fed him today']);
  });

  test('the same words on purpose are two comments', () async {
    await post('Good boy');
    await post('Good boy');
    expect(rows.values, ['Good boy', 'Good boy']);
  });
}
