import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../comments/comments_repository.dart';
import '../comments/dog_comment.dart';
import '../comments/report.dart';
import '../dogs/dog.dart';
import '../dogs/dog_repository.dart' show newDogId;
import 'rows.dart';

/// `comments`, `reports` and `blocks` (ADR-0049). Server times, the author id
/// and the daily caps are set by triggers, as the rules did on Firestore.
class SupabaseCommentsRepository implements CommentsRepository {
  SupabaseCommentsRepository(this._db, {DateTime Function()? now})
      : _now = now ?? DateTime.now;
  final sb.SupabaseClient _db;
  final DateTime Function() _now;

  static DogComment comment(Map<String, dynamic> r) {
    final author = r['author_id'] as String?;
    final body = (r['body'] as String?) ?? '';
    // deleted_at isn't read (hidden from clients): the table keeps a deleted
    // comment's body empty and a live one's non-blank, so an empty body is
    // the tombstone. Its date stands in; nothing shows when it was deleted.
    final created = time(r['created_at']);
    return DogComment(
      id: r['id'] as String,
      body: body,
      authorId: (author == null || author.isEmpty) ? null : author,
      authorName: r['author_name'] as String?,
      createdAt: created,
      deletedAt: time(r['deleted_at']) ??
          (body.trim().isEmpty ? (created ?? DateTime.utc(1970)) : null),
    );
  }

  @override
  Stream<List<DogComment>> watchComments(String dogId) => watchRead(
        _db,
        'comments',
        () async => [
          for (final r in await _db
              .from('comments')
              // Not deleted_at: an empty body is the tombstone.
              .select('id, body, author_id, author_name, created_at')
              .eq('dog_id', dogId)
              .order('created_at')
              .order('id'))
            comment(r),
        ],
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'dog_id', value: dogId),
        deleteKey: 'id',
        shownKeys: (comments) => comments.map((c) => c.id),
      );

  /// Comments that didn't go through. One may be saved with only its answer
  /// lost, so the same words soon after go again under the same id.
  final _unanswered =
      <(String, String, String), ({String id, DateTime at})>{};

  /// Later than this, the same words are a new comment.
  static const _retryFor = Duration(minutes: 10);

  @override
  Future<void> postComment({
    required String dogId,
    required String body,
    required String authorId,
    required String authorName,
  }) async {
    final key = (authorId, dogId, body);
    final before = _unanswered[key];
    final again = before != null && _now().difference(before.at) < _retryFor;
    final id = again ? before.id : newDogId();
    _unanswered[key] = (id: id, at: _now());
    try {
      await _db.from('comments').insert(
          {'id': id, 'dog_id': dogId, 'body': body, 'author_name': authorName});
    } on sb.PostgrestException catch (e) {
      // Saved the first time, with only its answer lost? The daily limit and
      // the dog's status are checked before the id, so those refuse it too.
      if (!again || !const {'23505', 'P0429', '23514'}.contains(e.code)) {
        rethrow;
      }
      final saved = await _db
          .from('comments')
          .select('body')
          .eq('id', id)
          .maybeSingle();
      if (((saved?['body'] as String?) ?? '').isEmpty) {
        if (e.code != '23505') rethrow;
        // Saved and deleted since: this is a new one.
        _unanswered.remove(key);
        return postComment(
            dogId: dogId, body: body, authorId: authorId, authorName: authorName);
      }
    }
    _unanswered.remove(key);
  }

  /// An empty body is the tombstone; the trigger stamps `deleted_at`.
  @override
  Future<void> deleteOwnComment({required String dogId, required String commentId}) async {
    await _db.from('comments').update({'body': ''}).eq('id', commentId).eq('dog_id', dogId);
  }

  @override
  Future<void> reportComment({
    required String dogId,
    required DogComment comment,
    required ReportReason reason,
    required String reporterId,
  }) =>
      _report(ReportTarget.comment, dogId, comment.body, reason,
          commentId: comment.id, authorId: comment.authorId);

  @override
  Future<void> reportDog({
    required Dog dog,
    required ReportReason reason,
    required String reporterId,
    String? photoId,
  }) =>
      _report(photoId == null ? ReportTarget.dog : ReportTarget.photo, dog.id,
          dogReportSnapshot(dog), reason,
          authorId: dog.registeredBy, photoId: photoId);

  Future<void> _report(
    ReportTarget target,
    String dogId,
    String snapshot,
    ReportReason reason, {
    String? commentId,
    String? authorId,
    String? photoId,
  }) async {
    await _db.from('reports').insert({
      'target_type': target.wireValue,
      'dog_id': dogId,
      'comment_id': ?commentId,
      'photo_id': ?photoId,
      if (authorId != null && authorId.isNotEmpty) 'author_id': authorId,
      'body_snapshot': snapshot,
      'reason': reason.wireValue,
    });
  }

  @override
  Stream<Set<String>> watchBlockedUserIds(String uid) => watchRead(
        _db,
        'blocks',
        () async => {
          for (final r in await _db.from('blocks').select('blocked_id').eq('user_id', uid))
            r['blocked_id'] as String,
        },
        filter: sb.PostgresChangeFilter(
            type: sb.PostgresChangeFilterType.eq, column: 'user_id', value: uid),
      );

  @override
  Future<void> blockUser({required String uid, required String blockedUid}) async {
    await _db.from('blocks').upsert(
      {'user_id': uid, 'blocked_id': blockedUid},
      onConflict: 'user_id,blocked_id',
      ignoreDuplicates: true,
    );
  }

  @override
  Future<void> unblockUser({required String uid, required String blockedUid}) async {
    await _db.from('blocks').delete().eq('user_id', uid).eq('blocked_id', blockedUid);
  }
}
