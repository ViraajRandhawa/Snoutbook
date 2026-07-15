import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dogs/dog_repository.dart' show firestoreProvider;
import 'chat_message.dart';
import 'chat_room.dart';

/// The app's view of Paw Pack Chats (F-015). Presentation/application depend
/// only on this interface, so every chat flow is exercisable without Firebase
/// (ADR-0016) — exactly as `AuthRepository` and `DogRepository` are.
abstract class ChatRepository {
  /// The seeded room set, in fixed [ChatRoom.sortOrder] — never activity-ranked.
  Stream<List<ChatRoom>> watchRooms();

  /// A room's messages, oldest → newest. Includes tombstones (the UI renders
  /// them as "message deleted"); excluding them server-side would leave holes
  /// that read as lost messages.
  Stream<List<ChatMessage>> watchMessages(String roomId);

  /// Posts a message. [authorId] must be the caller's own uid — `firestore.rules`
  /// enforces it; passing anything else fails the write rather than spoofing.
  Future<void> postMessage({
    required String roomId,
    required String body,
    required String authorId,
    required String authorName,
  });

  /// Tombstones the caller's own message (rules: author only).
  Future<void> deleteOwnMessage({
    required String roomId,
    required String messageId,
  });

  /// Files a report. Write-only by design: no client, including the reporter's,
  /// can read `reports/` back.
  Future<void> reportMessage({
    required String roomId,
    required ChatMessage message,
    required ReportReason reason,
    required String reporterId,
  });

  /// The caller's blocked-author list. A client-side mute (ADR-0018 invariant 3).
  Stream<Set<String>> watchBlockedUserIds(String uid);

  Future<void> blockUser({required String uid, required String blockedUid});

  Future<void> unblockUser({required String uid, required String blockedUid});
}

/// The real repository — the only layer that talks to Firestore for chat.
/// Returns domain types, never `DocumentSnapshot`s (frontend.md).
class FirestoreChatRepository implements ChatRepository {
  FirestoreChatRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _rooms =>
      _db.collection('chatRooms');

  CollectionReference<Map<String, dynamic>> _messages(String roomId) =>
      _rooms.doc(roomId).collection('messages');

  @override
  Stream<List<ChatRoom>> watchRooms() => _rooms
      .orderBy('sortOrder')
      .snapshots()
      .map((snap) => snap.docs.map(ChatRoom.fromDoc).toList());

  @override
  Stream<List<ChatMessage>> watchMessages(String roomId) => _messages(roomId)
      .orderBy('createdAt')
      .snapshots()
      .map((snap) => snap.docs.map(ChatMessage.fromDoc).toList());

  @override
  Future<void> postMessage({
    required String roomId,
    required String body,
    required String authorId,
    required String authorName,
  }) async {
    await _messages(roomId).add({
      'body': body,
      'authorId': authorId,
      // Denormalized: rendering a room must not fan out a users/ read per
      // message (data-model.md § messages).
      'authorName': authorName,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> deleteOwnMessage({
    required String roomId,
    required String messageId,
  }) async {
    // Tombstone, not delete: the row survives so report trails and the shape of
    // the conversation outlive the body (data-model.md § Deletion semantics).
    await _messages(roomId).doc(messageId).update({
      'body': '',
      'deletedAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<void> reportMessage({
    required String roomId,
    required ChatMessage message,
    required ReportReason reason,
    required String reporterId,
  }) async {
    await _db.collection('reports').add({
      'reporterId': reporterId,
      'roomId': roomId,
      'messageId': message.id,
      'authorId': message.authorId,
      // The evidence. Snapshotted because the author can tombstone the message
      // the moment they're reported.
      'bodySnapshot': message.body,
      'reason': reason.wireValue,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Stream<Set<String>> watchBlockedUserIds(String uid) => _db
      .collection('users')
      .doc(uid)
      .collection('blocks')
      .snapshots()
      .map((snap) => snap.docs.map((d) => d.id).toSet());

  @override
  Future<void> blockUser({
    required String uid,
    required String blockedUid,
  }) async {
    await _db
        .collection('users')
        .doc(uid)
        .collection('blocks')
        .doc(blockedUid)
        .set({'createdAt': FieldValue.serverTimestamp()});
  }

  @override
  Future<void> unblockUser({
    required String uid,
    required String blockedUid,
  }) async {
    await _db
        .collection('users')
        .doc(uid)
        .collection('blocks')
        .doc(blockedUid)
        .delete();
  }
}

/// Overridden with a fake in widget tests, exactly as `dogRepositoryProvider` is.
final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => FirestoreChatRepository(ref.watch(firestoreProvider)),
);

/// The seeded room set.
final chatRoomsProvider = StreamProvider<List<ChatRoom>>(
  (ref) => ref.watch(chatRepositoryProvider).watchRooms(),
);

/// Messages in one room, oldest → newest (tombstones included).
final chatMessagesProvider =
    StreamProvider.family<List<ChatMessage>, String>(
  (ref, roomId) => ref.watch(chatRepositoryProvider).watchMessages(roomId),
);
