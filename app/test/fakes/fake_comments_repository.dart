import 'dart:async';

import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/comments/dog_comment.dart';
import 'package:pawid/data/comments/report.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/features/comments/application/comments_controller.dart';

/// In-memory [CommentsRepository]: serves fixed comments and blocks, and
/// records every write so tests can assert on it. No Firebase.
class FakeCommentsRepository implements CommentsRepository {
  FakeCommentsRepository({
    this.comments = const [],
    this.blocked = const {},
  });

  final List<DogComment> comments;
  final Set<String> blocked;

  /// When true, every write throws, as a failed network write would.
  bool fail = false;

  /// What every write throws while [fail] is on.
  Object failure = Exception('write failed');

  final List<({String dogId, String body, String authorId, String authorName})>
      posted = [];
  /// While set, a post waits for it, as on a slow network.
  Completer<void>? hold;

  /// The id each try came with, failed ones too.
  final List<String?> ids = [];
  final List<String> deleted = [];
  final List<({String? commentId, String dogId, ReportReason reason, String reporterId})>
      reports = [];
  final List<String> blocks = [];

  void _maybeFail() {
    if (fail) throw failure;
  }

  @override
  Stream<List<DogComment>> watchComments(String dogId) =>
      Stream.value(List.of(comments));

  @override
  Future<void> postComment({
    required String dogId,
    required String body,
    required String authorId,
    required String authorName,
    String? id,
  }) async {
    ids.add(id);
    await hold?.future;
    _maybeFail();
    posted.add(
        (dogId: dogId, body: body, authorId: authorId, authorName: authorName));
  }

  @override
  Future<void> deleteOwnComment({
    required String dogId,
    required String commentId,
  }) async {
    _maybeFail();
    deleted.add(commentId);
  }

  @override
  Future<void> reportComment({
    required String dogId,
    required DogComment comment,
    required ReportReason reason,
    required String reporterId,
  }) async {
    _maybeFail();
    reports.add((
      commentId: comment.id,
      dogId: dogId,
      reason: reason,
      reporterId: reporterId,
    ));
  }

  /// The photo each [reportDog] named (null: the dog itself), in order.
  final reportedPhotos = <String?>[];

  @override
  Future<void> reportDog({
    required Dog dog,
    required ReportReason reason,
    required String reporterId,
    String? photoId,
  }) async {
    _maybeFail();
    reports.add(
        (commentId: null, dogId: dog.id, reason: reason, reporterId: reporterId));
    reportedPhotos.add(photoId);
  }

  @override
  Stream<Set<String>> watchBlockedUserIds(String uid) =>
      Stream.value(Set.of(blocked));

  @override
  Future<void> blockUser({required String uid, required String blockedUid}) async {
    _maybeFail();
    blocks.add(blockedUid);
  }

  @override
  Future<void> unblockUser({
    required String uid,
    required String blockedUid,
  }) async {
    _maybeFail();
    blocks.remove(blockedUid);
  }
}

/// In-memory rules agreement (uid -> when), in place of shared_preferences.
class FakeCommentRulesStore implements CommentRulesStore {
  final Map<String, DateTime> agreed = {};

  @override
  Future<DateTime?> agreedAt(String uid) async => agreed[uid];

  @override
  Future<void> recordAgreement(String uid, DateTime at) async =>
      agreed[uid] = at;
}
