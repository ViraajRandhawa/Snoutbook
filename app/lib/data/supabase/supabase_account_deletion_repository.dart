
import '../account/account_deletion_repository.dart';
import '../auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import '../../core/errors/crash_reporter.dart';

/// One `delete_my_account` call (ADR-0049): the database cascades the
/// profile, points, answers, meets, push devices and comments, takes the
/// name off the dogs and pins, and deletes the Auth user, all in one
/// transaction. The steps are shown so the screen reads the same.
///
/// The profile photo's file is not in the database: berry removes it first
/// ([removeAvatar], `DELETE /v1/me/avatar`), best effort, so a berry that is
/// down never blocks a deletion.
class SupabaseAccountDeletionRepository implements AccountDeletionRepository {
  SupabaseAccountDeletionRepository(this._db, this._auth, {this.removeAvatar});
  final sb.SupabaseClient _db;
  final AuthRepository _auth;
  final Future<void> Function()? removeAvatar;

  @override
  Future<void> deleteAccount({required String uid, void Function(DeletionStep step)? onProgress}) async {
    if (_db.auth.currentUser?.id != uid) throw StateError('Not signed in as $uid');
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
      reportFailure('sign out after delete', e);
    }
  }
}
