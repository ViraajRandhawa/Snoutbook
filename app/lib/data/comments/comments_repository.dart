import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/keep_for.dart';
import '../../core/state/no_retry.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show firestoreProvider;
import 'dog_comment.dart';
import 'report.dart';
import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_comments_repository.dart';

/// Comments on dog profiles, reports and blocks (F-016). Presentation depends
/// only on this interface, so every comment flow runs in tests without
/// Firebase (ADR-0016).
abstract class CommentsRepository {
  /// A dog's comments, oldest first. Includes tombstones, so the UI can show
  /// "Comment deleted" rather than a gap.
  Stream<List<DogComment>> watchComments(String dogId);

  /// [authorId] must be the caller's own uid; `firestore.rules` rejects
  /// anything else. The same [id] again is the same comment: a retry whose
  /// first try was saved after all posts nothing twice (Supabase only).
  Future<void> postComment({
    required String dogId,
    required String body,
    required String authorId,
    required String authorName,
    String? id,
  });

  /// Tombstones the caller's own comment (rules: author only).
  Future<void> deleteOwnComment({
    required String dogId,
    required String commentId,
  });

  /// Files a report on a comment. Write-only: nobody, the reporter included,
  /// can read `reports/` back.
  Future<void> reportComment({
    required String dogId,
    required DogComment comment,
    required ReportReason reason,
    required String reporterId,
  });

  /// Files a report on a dog profile itself, or with [photoId] on one of
  /// its photos (ADR-0052: enough reports hide it until reviewed).
  Future<void> reportDog({
    required Dog dog,
    required ReportReason reason,
    required String reporterId,
    String? photoId,
  });

  /// The caller's blocked people. A private, client-side mute: blocked
  /// people's comments are hidden for the caller only.
  Stream<Set<String>> watchBlockedUserIds(String uid);

  Future<void> blockUser({required String uid, required String blockedUid});

  Future<void> unblockUser({required String uid, required String blockedUid});
}

/// The only layer that talks to Firestore for comments. Returns domain
/// types, never `DocumentSnapshot`s (frontend.md).
class FirestoreCommentsRepository implements CommentsRepository {
  FirestoreCommentsRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> _comments(String dogId) =>
      _db.collection('dogs').doc(dogId).collection('comments');

  CollectionReference<Map<String, dynamic>> _blocks(String uid) =>
      _db.collection('users').doc(uid).collection('blocks');

  @override
  Stream<List<DogComment>> watchComments(String dogId) => _comments(dogId)
      .orderBy('createdAt')
      .snapshots()
      .map((snap) => snap.docs.map(DogComment.fromDoc).toList());

  @override
  Future<void> postComment({
    required String dogId,
    required String body,
    required String authorId,
    required String authorName,
    String? id,
  }) async {
    await _comments(dogId).add({
      'body': body,
      'authorId': authorId,
      // Copied onto the comment so showing a list needs no users/ read each.
      'authorName': authorName,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> deleteOwnComment({
    required String dogId,
    required String commentId,
  }) async {
    await _comments(dogId).doc(commentId).update({
      'body': '',
      'deletedAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> reportComment({
    required String dogId,
    required DogComment comment,
    required ReportReason reason,
    required String reporterId,
  }) =>
      _report(
        target: ReportTarget.comment,
        dogId: dogId,
        commentId: comment.id,
        authorId: comment.authorId,
        // Copied now: the author can delete the comment once reported.
        snapshot: comment.body,
        reason: reason,
        reporterId: reporterId,
      );

  /// Firebase is frozen (ADR-0049): its rules know neither photo reports nor
  /// the `sexual` reason, so a photo report is a report on the dog, filed as
  /// "other".
  @override
  Future<void> reportDog({
    required Dog dog,
    required ReportReason reason,
    required String reporterId,
    String? photoId,
  }) =>
      _report(
        target: ReportTarget.dog,
        dogId: dog.id,
        authorId: dog.registeredBy,
        snapshot: dogReportSnapshot(dog),
        reason: reason == ReportReason.sexual ? ReportReason.other : reason,
        reporterId: reporterId,
      );

  Future<void> _report({
    required ReportTarget target,
    required String dogId,
    String? commentId,
    String? authorId,
    required String snapshot,
    required ReportReason reason,
    required String reporterId,
  }) async {
    await _db.collection('reports').add({
      'targetType': target.wireValue,
      'dogId': dogId,
      'commentId': ?commentId,
      // Omitted, not null, once the person has left: the rules accept a
      // missing authorId but not a null one.
      if (authorId != null && authorId.isNotEmpty) 'authorId': authorId,
      'bodySnapshot': snapshot,
      'reason': reason.wireValue,
      'reporterId': reporterId,
      'createdAt': FieldValue.serverTimestamp(),
      // Deleted by a Firestore TTL policy after about a year (report.dart).
      'expireAt': Timestamp.fromDate(reportExpireAt(DateTime.now())),
    });
  }

  @override
  Stream<Set<String>> watchBlockedUserIds(String uid) => _blocks(uid)
      .snapshots()
      .map((snap) => snap.docs.map((d) => d.id).toSet());

  @override
  Future<void> blockUser({
    required String uid,
    required String blockedUid,
  }) async {
    await _blocks(uid)
        .doc(blockedUid)
        .set({'createdAt': FieldValue.serverTimestamp()});
  }

  @override
  Future<void> unblockUser({
    required String uid,
    required String blockedUid,
  }) async {
    await _blocks(uid).doc(blockedUid).delete();
  }
}

/// Overridden with a fake in widget tests, as `dogRepositoryProvider` is.
final commentsRepositoryProvider = Provider<CommentsRepository>(
  (ref) => kSupabase
      ? SupabaseCommentsRepository(ref.watch(supabaseClientProvider))
      : FirestoreCommentsRepository(ref.watch(firestoreProvider)),
);

/// One dog's comments, oldest first (tombstones included). autoDispose: the
/// channel closes a minute after the comments leave the screen (M20).
final dogCommentsProvider = StreamProvider.autoDispose.family<List<DogComment>, String>(
  (ref, dogId) {
    keepFor(ref, kPageKeep);
    return ref.watch(commentsRepositoryProvider).watchComments(dogId);
  },
  retry: noRetry,
);
