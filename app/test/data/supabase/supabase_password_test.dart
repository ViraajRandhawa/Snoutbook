import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/supabase_auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// What the server's answers to a new password and a repeated mail become
/// (sb43): "same password" is done, "too soon" is not a lost connection.
String _jwt() {
  String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({
        'sub': 'u-1',
        'role': 'authenticated',
        'exp': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
      })}.sig';
}

void main() {
  late String updateError;

  Future<SupabaseAuthRepository> signedIn() async {
    final user = {
      'id': 'u-1',
      'aud': 'authenticated',
      'created_at': '2026-12-22T00:00:00Z',
      'app_metadata': <String, Object?>{},
      'user_metadata': <String, Object?>{},
    };
    final client = sb.SupabaseClient(
      'https://x.supabase.co',
      'anon',
      // No storage in a test, so no PKCE; the answers are the same.
      authOptions: const sb.AuthClientOptions(
          autoRefreshToken: false, authFlowType: sb.AuthFlowType.implicit),
      httpClient: MockClient((req) async {
        http.Response refuse(int status, String code) => http.Response(
            jsonEncode({'code': status, 'error_code': code, 'msg': code}), status);
        return switch ((req.method, req.url.path)) {
          ('POST', '/auth/v1/token') => http.Response(
              jsonEncode({
                'access_token': _jwt(),
                'token_type': 'bearer',
                'expires_in': 3600,
                'refresh_token': 'r',
                'user': user,
              }),
              200),
          ('PUT', '/auth/v1/user') => refuse(422, updateError),
          ('POST', '/auth/v1/otp') => refuse(429, 'over_email_send_rate_limit'),
          _ => http.Response('{}', 200),
        };
      }),
    );
    addTearDown(client.dispose);
    final repo = SupabaseAuthRepository(client);
    await repo.signInWithEmail('asha@example.com', 'secret123');
    return repo;
  }

  test('setting the password the account already has counts as done', () async {
    updateError = 'same_password';
    await (await signedIn()).setPassword('secret123');
  });

  test('a weak password is still refused', () async {
    updateError = 'weak_password';
    await expectLater(
      (await signedIn()).setPassword('password'),
      throwsA(isA<AuthFailure>().having((e) => e.kind, 'kind', AuthFailureKind.weakPassword)),
    );
  });

  test('a second link within the minute is "too soon"', () async {
    updateError = '';
    await expectLater(
      (await signedIn()).sendSignUpLink('asha@example.com'),
      throwsA(isA<AuthFailure>().having((e) => e.kind, 'kind', AuthFailureKind.tooSoon)),
    );
  });
}
