import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/chat/chat_message.dart';
import '../../../data/chat/chat_repository.dart';
import '../../auth/application/auth_controller.dart';

/// The caller's blocked-author set. Empty while signed out or still loading —
/// the UI must not block-filter optimistically against an unknown list.
final blockedUserIdsProvider = StreamProvider<Set<String>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return Stream.value(const <String>{});
  return ref.watch(chatRepositoryProvider).watchBlockedUserIds(user.uid);
});

/// A room's messages with blocked authors removed.
///
/// Blocking is a **client-side mute** (ADR-0018 invariant 3). The filter lives
/// here rather than in the query because Firestore can't express "not in this
/// other user's subcollection", and because a block must produce no signal the
/// blocked person can observe. Honest consequence: the mute is only as strong
/// as this client.
final visibleMessagesProvider =
    Provider.family<AsyncValue<List<ChatMessage>>, String>((ref, roomId) {
  final messages = ref.watch(chatMessagesProvider(roomId));
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const <String>{};
  return messages.whenData(
    (list) => list
        .where((m) => m.authorId == null || !blocked.contains(m.authorId))
        .toList(),
  );
});

/// Actions on one room: post, delete-own, report, block.
///
/// A plain object rather than an `AsyncNotifier` (ADR-0016's default) because
/// none of these actions own screen state — they're one-shot commands whose
/// only outcome the UI cares about is "did it work". Each returns a bool and the
/// screen says so; there is no partial state worth modelling. Every guard here
/// is a fail-fast convenience: `firestore.rules` is the real enforcement.
class ChatRoomController {
  const ChatRoomController(this._ref, this.roomId);

  final Ref _ref;
  final String roomId;

  ChatRepository get _repo => _ref.read(chatRepositoryProvider);

  /// Posts [body] as the signed-in user. False when there's no user, or the
  /// body is empty/over-long — the same limits the rules enforce.
  Future<bool> send(String body) async {
    final user = _ref.read(currentUserProvider);
    final trimmed = body.trim();
    if (user == null || trimmed.isEmpty || trimmed.length > kMaxMessageLength) {
      return false;
    }
    try {
      await _repo.postMessage(
        roomId: roomId,
        body: trimmed,
        authorId: user.uid,
        authorName: user.displayName,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteOwn(String messageId) async {
    try {
      await _repo.deleteOwnMessage(roomId: roomId, messageId: messageId);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> report(ChatMessage message, ReportReason reason) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return false;
    try {
      await _repo.reportMessage(
        roomId: roomId,
        message: message,
        reason: reason,
        reporterId: user.uid,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> block(String blockedUid) async {
    final user = _ref.read(currentUserProvider);
    // Blocking yourself would silently empty your own messages from the room.
    if (user == null || user.uid == blockedUid) return false;
    try {
      await _repo.blockUser(uid: user.uid, blockedUid: blockedUid);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> unblock(String blockedUid) async {
    final user = _ref.read(currentUserProvider);
    if (user == null) return false;
    try {
      await _repo.unblockUser(uid: user.uid, blockedUid: blockedUid);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final chatRoomControllerProvider =
    Provider.family<ChatRoomController, String>(ChatRoomController.new);
