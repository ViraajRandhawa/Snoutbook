import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    Provider.family<AsyncValue<List<DogComment>>, String>((ref, dogId) {
  final comments = ref.watch(dogCommentsProvider(dogId));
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

  Future<PostResult> post(String body) async {
    final user = _ref.read(currentUserProvider);
    final trimmed = body.trim();
    if (user == null || trimmed.isEmpty || trimmed.length > kMaxCommentLength) {
      return PostResult.invalid;
    }
    if (commentIsBlocked(trimmed)) return PostResult.filtered;
    try {
      await _repo.postComment(
        dogId: dogId,
        body: trimmed,
        authorId: user.uid,
        authorName: user.displayName,
      );
      return PostResult.posted;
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

  Future<bool> reportDog(Dog dog, ReportReason reason) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return false;
    return _attempt(() => _repo.reportDog(
          dog: dog,
          reason: reason,
          reporterId: user.uid,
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

/// Whether this person has agreed to the comment rules. Kept on the device per
/// uid: the rules sheet is a reminder before a first comment, not a record
/// anyone relies on, so it does not need a server write.
abstract class CommentRulesStore {
  Future<bool> hasAgreed(String uid);
  Future<void> recordAgreement(String uid);
}

class PrefsCommentRulesStore implements CommentRulesStore {
  static String _key(String uid) => 'comment_rules_agreed_$uid';

  @override
  Future<bool> hasAgreed(String uid) async =>
      (await SharedPreferences.getInstance()).getBool(_key(uid)) ?? false;

  @override
  Future<void> recordAgreement(String uid) async {
    await (await SharedPreferences.getInstance()).setBool(_key(uid), true);
  }
}

/// Overridden with an in-memory store in tests.
final commentRulesStoreProvider =
    Provider<CommentRulesStore>((ref) => PrefsCommentRulesStore());
