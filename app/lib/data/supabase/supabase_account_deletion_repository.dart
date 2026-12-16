import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../account/account_deletion_repository.dart';
import '../auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// One `delete_my_account` call (ADR-0049): the database cascades the
/// profile, points, answers, meets, push devices and comments, takes the
/// name off the dogs and pins, and deletes the Auth user, all in one
/// transaction. The steps are shown so the screen reads the same.
///
/// The profile photo's file is not in the database: berry removes it first
/// ([removeAvatar], `DELETE /v1/me/avatar`), best effort, so a berry that is
/// down never blocks a deletion.
///
/// An account that signs in with Apple has its Apple tokens revoked first
/// (guideline 5.1.1(v), [revokeAppleBeforeDeletion]): Apple asks the person
/// to confirm once more, and berry trades that code for the revoke.
class SupabaseAccountDeletionRepository implements AccountDeletionRepository {
  SupabaseAccountDeletionRepository(this._db, this._auth,
      {this.removeAvatar, this.revokeApple, this.appleCode = appleAuthorizationCode});
  final sb.SupabaseClient _db;
  final AuthRepository _auth;
  final Future<void> Function()? removeAvatar;

  /// Berry's `POST /v1/account/apple-revoke`; null skips the revoke.
  final Future<bool> Function(String code)? revokeApple;

  /// A fresh Sign in with Apple authorization code.
  final Future<String?> Function() appleCode;

  @override
  Future<void> deleteAccount({required String uid, void Function(DeletionStep step)? onProgress}) async {
    final user = _db.auth.currentUser;
    if (user?.id != uid) throw StateError('Not signed in as $uid');
    final revoke = revokeApple;
    if (revoke != null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        signsInWithApple(user!.appMetadata)) {
      await revokeAppleBeforeDeletion(code: appleCode, revoke: revoke);
    }
    for (final step in DeletionStep.values.take(DeletionStep.values.length - 1)) {
      onProgress?.call(step);
    }
    try {
      await removeAvatar?.call();
    } on Object {
      // Best effort; see the class comment.
    }
    await _db.rpc<void>('delete_my_account');
    onProgress?.call(DeletionStep.authRecord);
    try {
      await _auth.signOut();
    } on AuthFailure catch (e) {
      // The phone's copy of the session is gone before Supabase is asked; its
      // /logout then answers 403 for a user it no longer has (M27). The
      // account is deleted: that is no failure.
      debugPrint('sign out after delete: $e');
    }
  }
}

/// Whether the account has Sign in with Apple among its ways in (Supabase's
/// `app_metadata.providers`, or `provider` on older rows).
bool signsInWithApple(Map<String, dynamic> appMetadata) {
  final providers = appMetadata['providers'];
  if (providers is List && providers.contains('apple')) return true;
  return appMetadata['provider'] == 'apple';
}

/// Revokes the account's Apple tokens before the deletion, best effort: only
/// the person backing out of Apple's sheet stops the deletion (they chose
/// not to go on; [AuthFailureKind.cancelled]). Anything else (no code, Apple
/// or berry down, berry without the key) lets the deletion go ahead, and the
/// person can still remove Snoutbook under Apple Account → Sign in with Apple,
/// as the privacy policy (clause 13.2) says.
Future<void> revokeAppleBeforeDeletion({
  required Future<String?> Function() code,
  required Future<bool> Function(String code) revoke,
}) async {
  final String? fresh;
  try {
    fresh = await code();
  } on AuthFailure catch (e) {
    if (e.kind == AuthFailureKind.cancelled) rethrow;
    debugPrint('apple code for revoke: $e');
    return;
  } on Object catch (e) {
    debugPrint('apple code for revoke: $e');
    return;
  }
  if (fresh == null || fresh.isEmpty) return;
  try {
    final ok = await revoke(fresh);
    if (!ok) debugPrint('apple revoke: not revoked');
  } on Object catch (e) {
    debugPrint('apple revoke: $e');
  }
}

/// Asks Apple for a fresh authorization code (no name or email: only the
/// code is needed). Backing out is [AuthFailureKind.cancelled].
Future<String?> appleAuthorizationCode() async {
  try {
    final cred = await SignInWithApple.getAppleIDCredential(scopes: const []);
    return cred.authorizationCode;
  } on SignInWithAppleAuthorizationException catch (e) {
    if (e.code == AuthorizationErrorCode.canceled) {
      throw const AuthFailure(AuthFailureKind.cancelled);
    }
    rethrow;
  }
}
