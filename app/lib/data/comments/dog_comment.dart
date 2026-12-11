import 'package:cloud_firestore/cloud_firestore.dart';

import '../stored_time.dart';

/// Maximum comment length. Mirrored in `firestore.rules`, which is the real
/// enforcement (a modified client ignores this constant); this one gives the
/// composer an honest counter.
const kMaxCommentLength = 500;

/// One comment on a dog's profile (`dogs/{dogId}/comments/{id}`, F-016).
///
/// Comments cannot be edited: an edited comment defeats the report trail.
/// Deleting one is a tombstone (`body: ''` plus `deletedAt`), never a hard
/// delete, so a report still points at something.
class DogComment {
  const DogComment({
    required this.id,
    required this.body,
    required this.createdAt,
    this.authorId,
    this.authorName,
    this.deletedAt,
  });

  final String id;

  /// `''` once deleted. Check [isDeleted] before rendering it.
  final String body;

  /// `null` once the author deletes their account (stored as `''`, which is
  /// no uid). Account deletion also blanks the body, so such a comment is
  /// always [isDeleted] as well.
  final String? authorId;
  final String? authorName;

  /// Server timestamp. Null only in the moment before the server write
  /// resolves (Firestore's local echo).
  final DateTime? createdAt;

  final DateTime? deletedAt;

  /// The database keeps a deleted comment's body empty and a live one's
  /// non-blank, so the body alone says so where `deleted_at` isn't read.
  bool get isDeleted => deletedAt != null || body.trim().isEmpty;

  factory DogComment.fromMap(String id, Map<String, dynamic> data) {
    final author = data['authorId'] as String?;
    return DogComment(
      id: id,
      body: (data['body'] as String?) ?? '',
      authorId: (author == null || author.isEmpty) ? null : author,
      authorName: data['authorName'] as String?,
      createdAt: dateOf(data['createdAt']),
      deletedAt: dateOf(data['deletedAt']),
    );
  }

  factory DogComment.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      DogComment.fromMap(doc.id, doc.data() ?? const <String, dynamic>{});
}
