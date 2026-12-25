import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/state/told.dart';
import '../../../core/format/text_limits.dart';
import '../../../data/comments/comments_repository.dart';
import '../../../data/comments/dog_comment.dart';
import '../../../data/comments/report.dart';
import '../../../data/dogs/dog.dart';
import '../../auth/application/auth_controller.dart';
import 'comment_filter.dart';

/// The caller's blocked people. Empty while signed out or still loading: the
/// UI must not hide comments against a list it has not read yet.
final blockedUserIdsProvider = StreamProvider<Set<String>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <String>{});
  return ref.watch(commentsRepositoryProvider).watchBlockedUserIds(user.uid);
});

/// A dog's comments with blocked people's comments removed.
///
/// Blocking is a client-side mute (ADR-0021). The filter is here, not in the
/// query, because Firestore cannot express "not in this user's blocks", and
/// because a block must give the blocked person nothing to notice.
final visibleCommentsProvider =
    Provider.autoDispose.family<AsyncValue<List<DogComment>>, String>((ref, dogId) {
  final comments = ref.watch(dogCommentsProvider(dogId)).told;
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const <String>{};
  return comments.whenData(
    (list) => list
        .where((c) => c.authorId == null || !blocked.contains(c.authorId))
        .toList(),
  );
});

/// What happened when someone tried to post.
enum PostResult {
  posted,

  /// Empty, too long, or nobody signed in. The UI prevents these; the rules
  /// would refuse them anyway.
  invalid,

  /// Stopped by [commentIsBlocked]. Nothing was sent.
  filtered,

  /// Today's limit for comments is reached.
  dailyLimit,

  /// The dog takes no more comments: archived or deleted meanwhile.
  closed,

  /// The write failed (network, rules).
  failed,
}

/// Actions on one dog's comments: post, delete own, report, block, and report
/// the dog itself.
///
/// A plain object, not a notifier: these are one-shot commands with no screen
/// state worth keeping. The guards here fail fast; `firestore.rules` is the
/// real enforcement.
class CommentsController {
  const CommentsController(this._ref, this.dogId);

  final Ref _ref;
  final String dogId;

  CommentsRepository get _repo => _ref.read(commentsRepositoryProvider);

  /// [id] is the comment's own; the same one again is a retry.
  Future<PostResult> post(String body, {String? id}) async {
    final user = _ref.read(currentUserProvider);
    final trimmed = body.trim();
    if (user == null || trimmed.isEmpty || runeLength(trimmed) > kMaxCommentLength) {
      return PostResult.invalid;
    }
    if (commentIsBlocked(trimmed)) return PostResult.filtered;
    try {
      await _repo.postComment(
        dogId: dogId,
        body: trimmed,
        authorId: user.uid,
        authorName: user.displayName,
        id: id,
      );
      return PostResult.posted;
    } on PostgrestException catch (e) {
      return switch (e.code) {
        'P0429' => PostResult.dailyLimit,
        '23514' when e.message.contains('not active') => PostResult.closed,
        _ => PostResult.failed,
      };
    } catch (_) {
      return PostResult.failed;
    }
  }

  Future<bool> deleteOwn(String commentId) =>
      _attempt(() => _repo.deleteOwnComment(dogId: dogId, commentId: commentId));

  Future<bool> report(DogComment comment, ReportReason reason) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return false;
    return _attempt(() => _repo.reportComment(
          dogId: dogId,
          comment: comment,
          reason: reason,
          reporterId: user.uid,
        ));
  }

  Future<bool> reportDog(Dog dog, ReportReason reason, {String? photoId}) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return false;
    return _attempt(() => _repo.reportDog(
          dog: dog,
          reason: reason,
          reporterId: user.uid,
          photoId: photoId,
        ));
  }

  Future<bool> block(String blockedUid) async {
    final user = _ref.read(currentUserProvider);
    // Blocking yourself would hide your own comments from you.
    if (user == null || user.uid == blockedUid) return false;
    return _attempt(
        () => _repo.blockUser(uid: user.uid, blockedUid: blockedUid));
  }

  Future<bool> _attempt(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (_) {
      return false;
    }
  }
}

final commentsControllerProvider =
    Provider.family<CommentsController, String>(CommentsController.new);

/// When this person last agreed to the comment rules. Kept on the device per
/// uid: the rules sheet is a reminder before commenting, not a record anyone
/// relies on, so it does not need a server write.
abstract class CommentRulesStore {
  /// The last agreement on this device, or null if there is none.
  Future<DateTime?> agreedAt(String uid);
  Future<void> recordAgreement(String uid, DateTime at);
}

/// How long one agreement lasts. The IT Rules 2021, rule 3(1)(c), ask us to
/// remind users of the rules at least once a year, so the sheet comes back
/// after this (launch-compliance row 16).
const kCommentRulesValidFor = Duration(days: 365);

/// Whether an agreement made at [agreedAt] still counts at [now].
bool commentRulesStillAgreed(DateTime? agreedAt, DateTime now) =>
    agreedAt != null && now.difference(agreedAt) < kCommentRulesValidFor;

class PrefsCommentRulesStore implements CommentRulesStore {
  // A new key: the old `comment_rules_agreed_<uid>` flag had no date, so
  // people who agreed before the yearly rule are asked once more.
  static String _key(String uid) => 'comment_rules_agreed_at_$uid';

  @override
  Future<DateTime?> agreedAt(String uid) async {
    final ms = (await SharedPreferences.getInstance()).getInt(_key(uid));
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  @override
  Future<void> recordAgreement(String uid, DateTime at) async {
    await (await SharedPreferences.getInstance())
        .setInt(_key(uid), at.millisecondsSinceEpoch);
  }
}

/// The clock the rules check reads. Overridden in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Overridden with an in-memory store in tests.
final commentRulesStoreProvider =
    Provider<CommentRulesStore>((ref) => PrefsCommentRulesStore());
