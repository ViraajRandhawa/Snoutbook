import 'package:cloud_firestore/cloud_firestore.dart';

/// Maximum message length. Mirrored in `firestore.rules` — the rule is the real
/// enforcement (a modified client ignores this constant); this one exists to
/// give the composer an honest counter.
const kMaxMessageLength = 1000;

/// One message in a Paw Pack Chat room.
///
/// Invariants (ADR-0018): no reactions, no reply threading, no read receipts,
/// no edit history. Messages are **not editable** — an edited message defeats
/// the report trail. Deletion is a tombstone, never a hard delete.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.body,
    required this.createdAt,
    this.authorId,
    this.authorName,
    this.deletedAt,
  });

  final String id;

  /// Cleared to `''` when tombstoned. Never render this directly without
  /// checking [isDeleted] first.
  final String body;

  /// `null` once the author deletes their account — attribution degrades to
  /// "a neighbour" rather than vanishing (data-model.md § Deletion semantics).
  final String? authorId;
  final String? authorName;

  /// Server timestamp. Null only in the brief window before the server write
  /// resolves (Firestore's local echo), which the UI renders as "sending…".
  final DateTime? createdAt;

  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// Attribution shown to other people. Mirrors the dog-profile convention of
  /// degrading to a neighbourly placeholder rather than an empty string.
  String get displayAuthor => authorName ?? 'a neighbour';

  factory ChatMessage.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return ChatMessage(
      id: doc.id,
      body: (data['body'] as String?) ?? '',
      authorId: data['authorId'] as String?,
      authorName: data['authorName'] as String?,
      createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
      deletedAt: (data['deletedAt'] as Timestamp?)?.toDate(),
    );
  }
}

/// Why a message was reported. Mirrored in `firestore.rules` as an enum check.
///
/// `unsafeAdvice` exists because of [Principle 2]: a stranger telling another
/// stranger that a specific street dog is "safe" is the exact harm the product
/// refuses to do itself, and it does not fit "spam" or "harassment".
enum ReportReason {
  spam('spam', 'Spam or advertising'),
  harassment('harassment', 'Harassment or bullying'),
  hate('hate', 'Hate speech'),
  unsafeAdvice('unsafe-advice', 'Unsafe advice about a dog'),
  personalInfo('personal-info', "Someone's personal information"),
  other('other', 'Something else');

  const ReportReason(this.wireValue, this.label);

  /// The value written to Firestore — kept separate from the Dart name so
  /// renaming the enum can never silently break the rules' enum check.
  final String wireValue;
  final String label;
}
