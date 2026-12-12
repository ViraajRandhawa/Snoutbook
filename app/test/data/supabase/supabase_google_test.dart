import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/native_google.dart';
import 'package:pawid/data/supabase/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// The native Google sheet, scripted.
class _Google implements GoogleIdTokens {
  Object? fail;
  int signOuts = 0;

  @override
  Future<({String token, String nonce})> idToken() async {
    if (fail case final e?) throw e;
    return (token: 'google-id-token', nonce: 'raw-nonce');
  }

  @override
  Future<void> signOut() async => signOuts++;
}

String _jwt(Map<String, Object?> payload) {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part(payload)}.sig';
}

Map<String, Object?> _session() => {
      'access_token': _jwt({
        'sub': 'u-1',
        'role': 'authenticated',
        'exp': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
      }),
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'refresh',
      'user': {
        'id': 'u-1',
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'asha@example.com',
        'app_metadata': {'provider': 'google'},
        'user_metadata': {'full_name': 'Asha Rao'},
        'created_at': '2026-12-10T00:00:00Z',
      },
    };

void main() {
  late List<Map<String, Object?>> posts;
  late _Google google;
  late int claims;
  late bool refuseNonce;

  SupabaseAuthRepository repo() {
    final client = sb.SupabaseClient(
      'https://x.supabase.co',
      'anon',
      authOptions: const sb.AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((req) async {
        if (req.url.path == '/auth/v1/token' &&
            req.url.queryParameters['grant_type'] == 'id_token') {
          final body = jsonDecode(req.body) as Map<String, Object?>;
          posts.add(body);
          if (refuseNonce && body['nonce'] != null) {
            return http.Response(
                jsonEncode({'code': 400, 'error_code': 'bad_jwt',
                  'msg': 'Passed nonce and nonce in id_token should either both exist or not.'}),
                400);
          }
          return http.Response(jsonEncode(_session()), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.dispose);
    return SupabaseAuthRepository(client, google: google, afterSignIn: () async => claims++);
  }

  setUp(() {
    posts = [];
    google = _Google();
    claims = 0;
    refuseNonce = false;
  });

  test('Google on a phone: the native token and its nonce go to Supabase, '
      'no browser (sb31)', () async {
    final user = await repo().signInWithGoogle();
    expect(user.uid, 'u-1');
    expect(user.displayName, 'Asha Rao');
    expect(posts, hasLength(1));
    expect(posts.single['provider'], 'google');
    expect(posts.single['id_token'], 'google-id-token');
    expect(posts.single['nonce'], 'raw-nonce');
    expect(claims, 1, reason: 'the old account is claimed after Google too');
  });

  test('backing out of the Google sheet is a cancel, and nothing is sent', () async {
    google.fail = const AuthFailure(AuthFailureKind.cancelled);
    await expectLater(
      repo().signInWithGoogle(),
      throwsA(isA<AuthFailure>().having((f) => f.kind, 'kind', AuthFailureKind.cancelled)),
    );
    expect(posts, isEmpty);
  });

  test('a token with no nonce in it is tried once more without one', () async {
    refuseNonce = true;
    final user = await repo().signInWithGoogle();
    expect(user.uid, 'u-1');
    expect(posts.map((p) => p['nonce']), ['raw-nonce', null]);
  });

  test('signing out also forgets the Google account picked', () async {
    final r = repo();
    await r.signInWithGoogle();
    await r.signOut();
    expect(google.signOuts, 1);
  });

  test('Google SDK failures: back-outs cancel, the rest are errors', () {
    expect(googleFailure(GoogleSignInExceptionCode.canceled), AuthFailureKind.cancelled);
    expect(googleFailure(GoogleSignInExceptionCode.clientConfigurationError),
        AuthFailureKind.unknown);
    // L15: offline says so.
    expect(
        googleFailure(GoogleSignInExceptionCode.unknownError,
            'A network error occurred'),
        AuthFailureKind.network);
    expect(
        googleFailure(GoogleSignInExceptionCode.unknownError,
            'The Internet connection appears to be offline.'),
        AuthFailureKind.network);
  });

  test('a nonce is 32 URL-safe characters, new each time', () {
    final a = randomNonce(), b = randomNonce();
    expect(a, hasLength(32));
    expect(a, matches(RegExp(r'^[0-9A-Za-z._-]+$')));
    expect(a, isNot(b));
  });
}
