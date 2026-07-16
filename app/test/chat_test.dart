import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/chat/chat_message.dart';
import 'package:pawid/data/chat/chat_repository.dart';
import 'package:pawid/data/chat/chat_room.dart';
import 'package:pawid/features/chat/presentation/chat_room_screen.dart';

/// F015-T7. Chat exercised through provider overrides — no Firebase (ADR-0016).
///
/// Scope note: these cover the *client's* behaviour. They do NOT cover
/// `firestore.rules`, which is the only thing actually stopping a modified
/// client from spoofing an author or reading `reports/` — that's F015-T9 on the
/// emulator (TD-CHAT-RULES), and it is still owed.

class _FakeChatRepository implements ChatRepository {
  _FakeChatRepository({
    List<ChatMessage> messages = const [],
    Set<String> blocked = const {},
  })  : _messages = List.of(messages),
        _blocked = Set.of(blocked);

  final List<ChatMessage> _messages;
  final Set<String> _blocked;

  // Recorded calls, so tests can assert what the client actually sent.
  final List<Map<String, Object?>> posted = [];
  final List<Map<String, Object?>> reports = [];
  final List<String> deleted = [];

  @override
  Stream<List<ChatRoom>> watchRooms() => Stream.value(const [
        ChatRoom(
          id: 'indie',
          name: 'Indie Pack',
          description: 'Street mixes.',
          emoji: '🐕',
          sortOrder: 1,
        ),
      ]);

  @override
  Stream<List<ChatMessage>> watchMessages(String roomId) =>
      Stream.value(List.of(_messages));

  @override
  Future<void> postMessage({
    required String roomId,
    required String body,
    required String authorId,
    required String authorName,
  }) async {
    posted.add({
      'roomId': roomId,
      'body': body,
      'authorId': authorId,
      'authorName': authorName,
    });
  }

  @override
  Future<void> deleteOwnMessage({
    required String roomId,
    required String messageId,
  }) async =>
      deleted.add(messageId);

  @override
  Future<void> reportMessage({
    required String roomId,
    required ChatMessage message,
    required ReportReason reason,
    required String reporterId,
  }) async {
    reports.add({
      'messageId': message.id,
      'reason': reason.wireValue,
      'reporterId': reporterId,
      'bodySnapshot': message.body,
    });
  }

  @override
  Stream<Set<String>> watchBlockedUserIds(String uid) =>
      Stream.value(Set.of(_blocked));

  @override
  Future<void> blockUser({
    required String uid,
    required String blockedUid,
  }) async =>
      _blocked.add(blockedUid);

  @override
  Future<void> unblockUser({
    required String uid,
    required String blockedUid,
  }) async =>
      _blocked.remove(blockedUid);
}

ChatMessage _msg(
  String id,
  String body, {
  String? authorId = 'them',
  String? authorName = 'Cosy Friend',
  DateTime? deletedAt,
}) =>
    ChatMessage(
      id: id,
      body: body,
      authorId: authorId,
      authorName: authorName,
      createdAt: DateTime(2026, 7, 15),
      deletedAt: deletedAt,
    );

Widget _room(_FakeChatRepository repo, {AppUser? user}) => ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: user ??
                const AppUser(uid: 'me', displayName: 'Sunny Neighbour'),
          ),
        ),
        chatRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MaterialApp(home: ChatRoomScreen(roomId: 'indie')),
    );

void main() {
  group('ChatRoomScreen', () {
    testWidgets('renders messages with their author', (tester) async {
      await tester.pumpWidget(
        _room(_FakeChatRepository(messages: [_msg('m1', 'Hello pack')])),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hello pack'), findsOneWidget);
      expect(find.text('Cosy Friend'), findsOneWidget);
    });

    testWidgets('a tombstoned message never shows its old body', (tester) async {
      await tester.pumpWidget(
        _room(
          _FakeChatRepository(
            messages: [
              _msg('m1', '', deletedAt: DateTime(2026, 7, 15)),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('message deleted'), findsOneWidget);
    });

    testWidgets('blocked authors are filtered out of the room', (tester) async {
      await tester.pumpWidget(
        _room(
          _FakeChatRepository(
            messages: [
              _msg('m1', 'From a blocked person', authorId: 'bad'),
              _msg('m2', 'From someone else', authorId: 'them'),
            ],
            blocked: {'bad'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('From a blocked person'), findsNothing);
      expect(find.text('From someone else'), findsOneWidget);
    });

    testWidgets('posting attributes the message to the signed-in user',
        (tester) async {
      final repo = _FakeChatRepository();
      await tester.pumpWidget(_room(repo));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '  Hi everyone  ');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(repo.posted, hasLength(1));
      // authorId is the caller's own uid — the client never gets to choose.
      expect(repo.posted.single['authorId'], 'me');
      expect(repo.posted.single['authorName'], 'Sunny Neighbour');
      // Trimmed, so whitespace-only messages can't sneak past the rules' 1-char
      // minimum.
      expect(repo.posted.single['body'], 'Hi everyone');
    });

    testWidgets('an empty message is never sent', (tester) async {
      final repo = _FakeChatRepository();
      await tester.pumpWidget(_room(repo));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(repo.posted, isEmpty);
    });

    testWidgets('reporting captures a body snapshot and the reporter',
        (tester) async {
      final repo = _FakeChatRepository(
        messages: [_msg('m1', 'This dog is totally safe to pet')],
      );
      await tester.pumpWidget(_room(repo));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('This dog is totally safe to pet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report this message'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unsafe advice about a dog'));
      await tester.pumpAndSettle();

      expect(repo.reports, hasLength(1));
      expect(repo.reports.single['reporterId'], 'me');
      expect(repo.reports.single['reason'], 'unsafe-advice');
      // Snapshotted: the author can tombstone the evidence the moment they're
      // reported, so the report must carry its own copy.
      expect(
        repo.reports.single['bodySnapshot'],
        'This dog is totally safe to pet',
      );
    });

    testWidgets('own messages offer delete, not report', (tester) async {
      final repo = _FakeChatRepository(
        messages: [_msg('m1', 'My own words', authorId: 'me', authorName: 'Me')],
      );
      await tester.pumpWidget(_room(repo));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('My own words'));
      await tester.pumpAndSettle();

      expect(find.text('Delete my message'), findsOneWidget);
      expect(find.text('Report this message'), findsNothing);

      await tester.tap(find.text('Delete my message'));
      await tester.pumpAndSettle();
      expect(repo.deleted, ['m1']);
    });

    testWidgets(
        'ADR-0018 invariants: no reactions, counts, or DM entry points exist',
        (tester) async {
      await tester.pumpWidget(
        _room(_FakeChatRepository(messages: [_msg('m1', 'Hello pack')])),
      );
      await tester.pumpAndSettle();

      // Invariant 1: no engagement mechanics anywhere on a chat surface.
      for (final icon in [
        Icons.thumb_up,
        Icons.thumb_up_outlined,
        Icons.favorite,
        Icons.add_reaction,
        Icons.add_reaction_outlined,
      ]) {
        expect(find.byIcon(icon), findsNothing, reason: 'no reactions (ADR-0018)');
      }
      // Invariant 3: no DMs.
      expect(find.byIcon(Icons.mail_outline), findsNothing);
    });
  });

  group('pseudonymFor', () {
    test('is stable for the same uid — one person reads as one voice', () {
      expect(pseudonymFor('abc123'), pseudonymFor('abc123'));
    });

    test('produces a two-word human name', () {
      expect(pseudonymFor('xyz789').split(' '), hasLength(2));
    });

    test('differs across uids often enough to distinguish voices', () {
      final names = {for (var i = 0; i < 40; i++) pseudonymFor('uid-$i')};
      // Collisions are allowed (it's a display name, not an identifier), but a
      // hash that buckets everyone into one name would make rooms unreadable.
      expect(names.length, greaterThan(10));
    });
  });
}
