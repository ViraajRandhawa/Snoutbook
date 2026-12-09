import '../account/account_deletion_repository.dart';
import '../auth/auth_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// One `delete_my_account` call (ADR-0049): the database cascades the
/// profile, points, answers, meets, push devices and comments, takes the
/// name off the dogs and pins, and deletes the Auth user, all in one
/// transaction. The steps are shown so the screen reads the same.
class SupabaseAccountDeletionRepository implements AccountDeletionRepository {
  SupabaseAccountDeletionRepository(this._db, this._auth);
  final sb.SupabaseClient _db;
  final AuthRepository _auth;

  @override
  Future<void> deleteAccount({required String uid, void Function(DeletionStep step)? onProgress}) async {
    if (_db.auth.currentUser?.id != uid) throw StateError('Not signed in as $uid');
    for (final step in DeletionStep.values.take(DeletionStep.values.length - 1)) {
      onProgress?.call(step);
    }
    await _db.rpc<void>('delete_my_account');
    onProgress?.call(DeletionStep.authRecord);
    await _auth.signOut();
  }
}
