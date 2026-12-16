import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/supabase/supabase_account_deletion_repository.dart';

void main() {
  group('signsInWithApple', () {
    test('providers list', () {
      expect(signsInWithApple({'providers': ['email', 'apple']}), isTrue);
      expect(signsInWithApple({'providers': ['google']}), isFalse);
    });
    test('older rows with provider only', () {
      expect(signsInWithApple({'provider': 'apple'}), isTrue);
      expect(signsInWithApple({}), isFalse);
    });
  });

  group('revokeAppleBeforeDeletion', () {
    test('sends the fresh code to berry', () async {
      final sent = <String>[];
      await revokeAppleBeforeDeletion(
          code: () async => 'c1', revoke: (c) async => (sent..add(c)).isNotEmpty);
      expect(sent, ['c1']);
    });

    test('backing out of Apple stops the deletion', () async {
      var called = false;
      await expectLater(
        revokeAppleBeforeDeletion(
            code: () async => throw const AuthFailure(AuthFailureKind.cancelled),
            revoke: (_) async => called = true),
        throwsA(isA<AuthFailure>().having((e) => e.kind, 'kind', AuthFailureKind.cancelled)),
      );
      expect(called, isFalse);
    });

    test('any other Apple failure lets the deletion go on', () async {
      var called = false;
      await revokeAppleBeforeDeletion(
          code: () async => throw StateError('apple down'), revoke: (_) async => called = true);
      await revokeAppleBeforeDeletion(
          code: () async => throw const AuthFailure(AuthFailureKind.network),
          revoke: (_) async => called = true);
      expect(called, isFalse);
    });

    test('no code: nothing sent', () async {
      var called = false;
      await revokeAppleBeforeDeletion(code: () async => null, revoke: (_) async => called = true);
      await revokeAppleBeforeDeletion(code: () async => '', revoke: (_) async => called = true);
      expect(called, isFalse);
    });

    test('berry refusing, down or not configured never stops the deletion', () async {
      await revokeAppleBeforeDeletion(code: () async => 'c', revoke: (_) async => false);
      await revokeAppleBeforeDeletion(code: () async => 'c', revoke: (_) async => throw Exception('503'));
    });
  });
}
