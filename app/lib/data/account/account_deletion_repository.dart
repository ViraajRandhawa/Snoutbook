import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai_client/ai_client.dart';
import '../auth/auth_repository.dart';
import '../dogs/dog_repository.dart' show firestoreProvider, storageProvider;
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_account_deletion_repository.dart';

/// The steps of account deletion, in the order they must run (F014-T3,
/// [Security § data deletion](../../../docs/02-architecture/security.md#data-deletion)).
///
/// The order is the whole design: **everything reversible happens before
/// anything irreversible.** Auth deletion is last because it is the one step
/// that cannot be retried — once the Auth record is gone the user can no longer
/// authenticate, and any Firestore work still outstanding becomes unreachable
/// orphan data that only a maintainer could clear. Every earlier step is
/// idempotent, so an interrupted run converges when repeated (F014-AC3).
enum DeletionStep {
  /// `scans` documents and their photos. No build of the app writes them, so
  /// the screen doesn't list them; any that exist still go.
  scans,

  /// Dogs the user registered are de-attributed, not deleted — they are
  /// community identities that outlive their registrant (ADR-0012).
  dogs,

  /// Comments lose both their text and their author (F-016).
  comments,

  /// `users/{uid}` and its private `blocks/*` subcollection.
  profile,

  /// The Firebase Auth record. Irreversible; always last.
  authRecord,
}

extension DeletionStepCopy on DeletionStep {
  /// What the progress UI says while this step runs.
  String get label => switch (this) {
        DeletionStep.scans => 'Deleting your data…',
        DeletionStep.dogs => 'Removing your map pins, and your name from your dogs…',
        DeletionStep.comments => 'Deleting your comments…',
        DeletionStep.profile => 'Deleting your profile, points and scan answers…',
        DeletionStep.authRecord => 'Closing your account…',
      };
}

/// Deletes everything personal about one account (F-014).
abstract class AccountDeletionRepository {
  /// Runs the whole sequence. Safe to call again after a failure: every step
  /// before [DeletionStep.authRecord] is idempotent.
  ///
  /// Throws `AuthFailure(requiresRecentLogin)` from the final step when the
  /// session is stale — by then all data work is already done, so the caller
  /// re-authenticates and calls again, and the earlier steps no-op.
  Future<void> deleteAccount({
    required String uid,
    void Function(DeletionStep step)? onProgress,
  });
}

class FirestoreAccountDeletionRepository implements AccountDeletionRepository {
  FirestoreAccountDeletionRepository(this._db, this._storage, this._auth);

  final FirebaseFirestore _db;
  final FirebaseStorage _storage;
  final AuthRepository _auth;

  /// Firestore caps a batch at 500 writes; stay clear of it.
  static const _batchLimit = 400;

  /// Dogs per de-attribution batch: each needs a `get` (pin delete) and an
  /// `existsAfter` (dog update) in the rules, and a batch may make 20.
  static const _dogsPerBatch = 5;

  /// How long account deletion spends on [_unlinkPhotos].
  static const _photosBudget = Duration(seconds: 20);

  /// What a de-attributed dog or comment shows instead of a name. The dog
  /// profile and comments UIs render this; it is not a magic value they parse.
  /// Mirrored in `firestore.rules` (validDeattribution on comments).
  static const deletedAttribution = 'a neighbor';

  @override
  Future<void> deleteAccount({
    required String uid,
    void Function(DeletionStep step)? onProgress,
  }) async {
    onProgress?.call(DeletionStep.scans);
    await _deleteScans(uid);

    onProgress?.call(DeletionStep.dogs);
    await _deattributeDogs(uid);

    onProgress?.call(DeletionStep.comments);
    await _deleteComments(uid);

    onProgress?.call(DeletionStep.profile);
    await _deleteBoard(uid);
    await _deleteProfile(uid);

    // Irreversible, and only now that everything above has succeeded.
    onProgress?.call(DeletionStep.authRecord);
    await _auth.deleteAccount();
  }

  /// Scan docs and their photos. The doc is deleted *after* its photo, so a
  /// failure mid-way leaves the doc as the record of what still needs clearing
  /// rather than orphaning an unreferenced object nobody can find.
  Future<void> _deleteScans(String uid) async {
    final snap = await _db.collection('scans').where('scannedBy', isEqualTo: uid).get();
    for (final doc in snap.docs) {
      final path = doc.data()['photoPath'] as String?;
      if (path != null && path.isNotEmpty) {
        try {
          await _storage.ref(path).delete();
        } on FirebaseException catch (e) {
          // Already gone is the desired end state, not a failure.
          if (e.code != 'object-not-found') rethrow;
        }
      }
      await doc.reference.delete();
    }
  }

  /// Dogs survive their registrant; only the attribution goes. `registeredBy`
  /// becomes `''`, which `firestore.rules`' `validDeattribution` permits as the
  /// only field a leaving user may change — and which makes the dog permanently
  /// uneditable, since no uid can satisfy the registrant-edit rule afterwards.
  /// That is intended and is stated in the confirmation copy.
  ///
  /// Each dog's map pin is deleted in the same batch, before the dog loses its
  /// registrant (ADR-0023): afterwards nobody could take the pin down, and the
  /// rules refuse a de-attribution while a pin exists. Deleting a pin that
  /// isn't there is a no-op, so this stays idempotent. Each dog costs two rules
  /// lookups and a batch may make 20, hence [_dogsPerBatch].
  Future<void> _deattributeDogs(String uid) async {
    final snap = await _db.collection('dogs').where('registeredBy', isEqualTo: uid).get();
    final docs = snap.docs;
    await _unlinkPhotos(uid, docs);
    for (var i = 0; i < docs.length; i += _dogsPerBatch) {
      final batch = _db.batch();
      for (final d in docs.skip(i).take(_dogsPerBatch)) {
        batch.delete(_db.collection('mapPins').doc(d.id));
        batch.update(d.reference, <String, Object?>{'registeredBy': ''});
      }
      await batch.commit();
    }
  }

  /// Takes the uploader's id off the photos of [dogs] (ADR-0043). Best effort,
  /// within [_photosBudget]: a photo may hold 900 KB, and neither a slow
  /// connection nor rules that don't know this change yet may keep an account
  /// from being deleted. The upkeep job clears whatever is left.
  Future<void> _unlinkPhotos(
    String uid,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> dogs,
  ) =>
      runWithinBudget(_photosBudget, [
        for (final dog in dogs)
          () async {
            final photos = await dog.reference
                .collection('photos')
                .where('uploadedBy', isEqualTo: uid)
                .get();
            await _commitInBatches(
              photos.docs.map((p) => (p.reference, {'uploadedBy': ''})),
            );
          },
      ]);

  /// Comments lose their text and their author, including comments the user
  /// had already deleted (those still carry the name). They are tombstoned,
  /// not hard-deleted, so reports keep pointing at something; the rules allow
  /// exactly this change (`validCommentDeattribution`). A collection-group
  /// query, because comments live under each dog: it needs the
  /// `comments.authorId` index override in `firestore.indexes.json` and the
  /// `/{path=**}/comments` read rule.
  Future<void> _deleteComments(String uid) async {
    final snap =
        await _db.collectionGroup('comments').where('authorId', isEqualTo: uid).get();
    await _commitInBatches(
      snap.docs.map(
        (d) => (
          d.reference,
          commentDeletionUpdate(
            alreadyDeleted: d.data().containsKey('deletedAt'),
            deletedAt: FieldValue.serverTimestamp(),
          ),
        ),
      ),
    );
  }

  /// `users/{uid}` last of the Firestore work: while it exists, attribution
  /// still resolves, so an interrupted run leaves the app coherent rather than
  /// showing dogs owned by a profile that has already vanished.
  /// The person's pack-board records (ADR-0031): their meets, their adds and
  /// their score. Other people's meets of dogs they added stay with those
  /// people; the de-attributed dogs simply stop earning anyone the +3.
  Future<void> _deleteBoard(String uid) async {
    for (final name in const ['meets', 'adds']) {
      final snap = await _db.collection(name).where('uid', isEqualTo: uid).get();
      for (final d in snap.docs) {
        await d.reference.delete();
      }
    }
    await _db.collection('scores').doc(uid).delete();
    // Scan confirmations this person made, approved or not, and their day's
    // quota (ADR-0036 §5; Privacy Policy 13.2).
    final confirmations = await _db
        .collection('scanConfirmations')
        .where('confirmerUid', isEqualTo: uid)
        .get();
    for (final d in confirmations.docs) {
      await d.reference.delete();
    }
    await _db.collection('confirmQuota').doc(uid).delete();
    // The note of a meet waiting for its pick (ADR-0038). The service clears
    // it within a day anyway, so rules that don't know it yet must not keep an
    // account from being deleted.
    try {
      await _db.collection('pendingMeets').doc(uid).delete();
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
    }
  }

  Future<void> _deleteProfile(String uid) async {
    final user = _db.collection('users').doc(uid);
    final blocks = await user.collection('blocks').get();
    for (final b in blocks.docs) {
      await b.reference.delete();
    }
    // The 18+ confirmation (age_confirmation_repository.dart).
    await user.collection('private').doc('consent').delete();
    // Push tokens and the "your dog was scanned" choice (round 7).
    await _db.collection('pushTokens').doc(uid).delete();
    await user.delete();
  }

  Future<void> _commitInBatches(
    Iterable<(DocumentReference<Map<String, dynamic>>, Map<String, Object?>)> writes,
  ) async {
    var batch = _db.batch();
    var n = 0;
    for (final (ref, data) in writes) {
      batch.update(ref, data);
      if (++n >= _batchLimit) {
        await batch.commit();
        batch = _db.batch();
        n = 0;
      }
    }
    if (n > 0) await batch.commit();
  }
}

/// Runs [steps] one after the other until they are done, one fails or [budget]
/// is used up. Never throws an [Exception]: what is left is someone else's job.
@visibleForTesting
Future<void> runWithinBudget(
  Duration budget,
  List<Future<void> Function()> steps,
) async {
  final clock = Stopwatch()..start();
  for (final step in steps) {
    final left = budget - clock.elapsed;
    if (left <= Duration.zero) return;
    try {
      await step().timeout(left);
    } on Exception {
      return;
    }
  }
}

/// The update account deletion writes to one of the user's comments. A comment
/// already deleted keeps its original `deletedAt` (the rules refuse a new one);
/// a live one is stamped with [deletedAt], normally the server timestamp.
Map<String, Object?> commentDeletionUpdate({
  required bool alreadyDeleted,
  required Object deletedAt,
}) =>
    {
      'body': '',
      'authorId': '',
      'authorName': FirestoreAccountDeletionRepository.deletedAttribution,
      if (!alreadyDeleted) 'deletedAt': deletedAt,
    };

/// Real repo by default; tests override with a fake.
final accountDeletionRepositoryProvider = Provider<AccountDeletionRepository>(
  (ref) => kSupabase
      ? SupabaseAccountDeletionRepository(
          ref.watch(supabaseClientProvider), ref.watch(authRepositoryProvider),
          removeAvatar: ref.watch(aiClientProvider).deleteAvatar,
          revokeApple: ref.watch(aiClientProvider).revokeApple)
      : FirestoreAccountDeletionRepository(
    ref.watch(firestoreProvider),
    ref.watch(storageProvider),
    ref.watch(authRepositoryProvider),
  ),
);
