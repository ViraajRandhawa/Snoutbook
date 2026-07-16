import 'package:cloud_firestore/cloud_firestore.dart';

/// A Paw Pack Chat room — one breed-scoped place to talk (ADR-0018).
///
/// Rooms are **seeded, not user-created** (ADR-0018 invariant 6): the doc ID is
/// a stable slug so seeding is idempotent and links are addressable.
///
/// Deliberately carries no `memberCount` / `messageCount` / `lastMessageAt`.
/// Those are engagement numbers (invariant 1), and without Cloud Functions
/// (ADR-0004) they'd have to be client-written to a shared doc — forgeable by
/// any modified client. See data-model.md § chatRooms.
class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.name,
    required this.description,
    required this.emoji,
    required this.sortOrder,
    this.breedId,
  });

  final String id;
  final String name;
  final String description;
  final String emoji;

  /// Fixed presentation order — *not* an activity ranking (invariant 4).
  final int sortOrder;

  /// Links to `breeds/{breedId}` where one exists. Rooms render fine without it.
  final String? breedId;

  factory ChatRoom.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return ChatRoom(
      id: doc.id,
      name: (data['name'] as String?) ?? doc.id,
      description: (data['description'] as String?) ?? '',
      emoji: (data['emoji'] as String?) ?? '🐾',
      sortOrder: (data['sortOrder'] as num?)?.toInt() ?? 0,
      breedId: data['breedId'] as String?,
    );
  }
}
