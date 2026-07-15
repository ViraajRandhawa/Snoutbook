import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/chat/chat_message.dart';
import '../../../data/chat/chat_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../application/chat_controller.dart';

/// PAW PACK CHAT ROOM (S-13). One breed room: chronological messages + composer.
///
/// ADR-0018 invariants this screen must keep — a reviewer should be able to
/// check them by reading it: no reactions, no likes, no counts, no user-profile
/// links, no DM entry point, no ranking (messages are ordered by `createdAt`
/// and nothing else).
class ChatRoomScreen extends ConsumerStatefulWidget {
  const ChatRoomScreen({required this.roomId, super.key});

  final String roomId;

  @override
  ConsumerState<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends ConsumerState<ChatRoomScreen> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final body = _composer.text;
    if (body.trim().isEmpty) return;
    final ok =
        await ref.read(chatRoomControllerProvider(widget.roomId)).send(body);
    if (!mounted) return;
    if (ok) {
      _composer.clear();
      // Jump to the newest message after the stream round-trips.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_scroll.hasClients) {
        await _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't send that — try again.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = ref.watch(currentUserProvider);
    final messages = ref.watch(visibleMessagesProvider(widget.roomId));
    final roomName = ref.watch(chatRoomsProvider).maybeWhen(
          data: (rooms) => rooms
              .where((r) => r.id == widget.roomId)
              .map((r) => '${r.emoji}  ${r.name}')
              .firstOrNull,
          orElse: () => null,
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(roomName ?? 'Paw Pack'),
        actions: [
          IconButton(
            tooltip: 'House rules',
            icon: const Icon(Icons.favorite_outline_rounded),
            onPressed: () => context.push('/chats/house-rules'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: messages.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (_, _) => const _RoomEmpty(
                  emoji: '🌧️',
                  title: "Couldn't load this pack",
                  subtitle: 'Check your connection and try again.',
                ),
                data: (list) {
                  if (list.isEmpty) {
                    return const _RoomEmpty(
                      emoji: '🦴',
                      title: 'Nobody’s said anything yet',
                      subtitle: 'Say hello — someone will be glad you did.',
                    );
                  }
                  return ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.m, AppSpace.m, AppSpace.m, AppSpace.s),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final message = list[i];
                      final isMine = user != null &&
                          message.authorId != null &&
                          message.authorId == user.uid;
                      // Group consecutive messages from the same author: only
                      // the first shows a name.
                      final previous = i > 0 ? list[i - 1] : null;
                      final showAuthor = !isMine &&
                          (previous == null ||
                              previous.authorId != message.authorId);
                      return _MessageBubble(
                        message: message,
                        isMine: isMine,
                        showAuthor: showAuthor,
                        roomId: widget.roomId,
                      );
                    },
                  );
                },
              ),
            ),
            if (user == null)
              const _SignedOutComposer()
            else
              _Composer(
                controller: _composer,
                onSend: _send,
                hintName: user.displayName,
              ),
          ],
        ),
      ),
      backgroundColor: theme.scaffoldBackgroundColor,
    );
  }
}

/// One message. Own messages are honey and right-aligned; everyone else's are
/// oat and left-aligned. Tombstones render as a muted placeholder — never the
/// old body.
class _MessageBubble extends ConsumerWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
    required this.showAuthor,
    required this.roomId,
  });

  final ChatMessage message;
  final bool isMine;
  final bool showAuthor;
  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    if (message.isDeleted) {
      return Align(
        alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.oat.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AppRadius.bubble),
          ),
          child: Text(
            'message deleted',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.mocha,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showAuthor)
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 3),
                child: Text(
                  // A name, not a link: tapping it goes nowhere by design
                  // (ADR-0018 invariant 2 — no user profiles).
                  message.displayAuthor,
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: AppColors.mocha),
                ),
              ),
            InkWell(
              borderRadius: BorderRadius.circular(AppRadius.bubble),
              onLongPress: () => _showActions(context, ref),
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  color: isMine ? AppColors.honey : AppColors.oat,
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(AppRadius.bubble),
                    topRight: const Radius.circular(AppRadius.bubble),
                    bottomLeft: Radius.circular(isMine ? AppRadius.bubble : 6),
                    bottomRight: Radius.circular(isMine ? 6 : AppRadius.bubble),
                  ),
                ),
                child: Text(
                  message.body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isMine ? Colors.white : AppColors.cocoa,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Long-press actions. Own message → delete. Someone else's → report/block.
  /// There is deliberately no "react" here (ADR-0018 invariant 1).
  Future<void> _showActions(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(chatRoomControllerProvider(roomId));

    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.sand,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            if (isMine)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: AppColors.danger),
                title: const Text('Delete my message'),
                subtitle: const Text(
                    'Everyone will see “message deleted” in its place.'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  controller.deleteOwn(message.id);
                },
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.flag_outlined,
                    color: AppColors.danger),
                title: const Text('Report this message'),
                subtitle: const Text('Sends it to the maintainer to review.'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _showReportSheet(context, controller);
                },
              ),
              if (message.authorId != null)
                ListTile(
                  leading: const Icon(Icons.block_rounded,
                      color: AppColors.mocha),
                  title: Text('Block ${message.displayAuthor}'),
                  subtitle: const Text(
                      'Hides their messages from you. They won’t be told.'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    controller.block(message.authorId!);
                  },
                ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showReportSheet(
    BuildContext context,
    ChatRoomController controller,
  ) async {
    if (!context.mounted) return;
    final reason = await showModalBottomSheet<ReportReason>(
      context: context,
      // Scrollable + height-capped: six reasons don't fit a short screen, and a
      // reason you can't reach is a report that doesn't get filed.
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'What’s wrong with it?',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ),
                ),
                for (final reason in ReportReason.values)
                  ListTile(
                    title: Text(reason.label),
                    onTap: () => Navigator.pop(sheetContext, reason),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
    if (reason == null || !context.mounted) return;
    final ok = await controller.report(message, reason);
    if (!context.mounted) return;
    // Never thank someone for a report that didn't land. On a safety surface a
    // false confirmation is worse than an error: they'd stop escalating.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Thanks — a maintainer will take a look.'
              : "Couldn't send that report. Please try again.",
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.onSend,
    required this.hintName,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final String hintName;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.m, AppSpace.s, AppSpace.m, AppSpace.m),
      decoration: const BoxDecoration(
        color: AppColors.cream,
        border: Border(top: BorderSide(color: AppColors.sand)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 6),
            child: Text(
              'Posting as $hintName',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: AppColors.mocha),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  maxLength: kMaxMessageLength,
                  maxLines: 4,
                  minLines: 1,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Say something kind…',
                    counterText: '',
                  ),
                  onSubmitted: (_) => onSend(),
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: FilledButton(
                  onPressed: onSend,
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(15),
                  ),
                  child: const Icon(Icons.send_rounded, size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Chat is gated on a real identity (ADR-0018 / TD-BETA-AUTH). If auth ever
/// resolves to null we say so plainly rather than showing a dead composer.
class _SignedOutComposer extends StatelessWidget {
  const _SignedOutComposer();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.m),
      decoration: const BoxDecoration(
        color: AppColors.oat,
        border: Border(top: BorderSide(color: AppColors.sand)),
      ),
      child: Text(
        'Sign in to join the conversation.',
        textAlign: TextAlign.center,
        style: Theme.of(context)
            .textTheme
            .bodyMedium
            ?.copyWith(color: AppColors.mocha),
      ),
    );
  }
}

class _RoomEmpty extends StatelessWidget {
  const _RoomEmpty({
    required this.emoji,
    required this.title,
    required this.subtitle,
  });

  final String emoji;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 52)),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style:
                  theme.textTheme.bodyMedium?.copyWith(color: AppColors.mocha),
            ),
          ],
        ),
      ),
    );
  }
}
