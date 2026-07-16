import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/chat/chat_room.dart';
import '../../../data/chat/chat_repository.dart';

/// PAW PACK CHATS — room list (S-12). The seeded breed rooms (ADR-0018).
///
/// This screen replaced the beta's browse-all "Community dogs" directory, which
/// was drift from scope-v1 ("My Dogs = registered by me"). Note for anyone
/// tempted to add one back: removing it did **not** make dog data private —
/// dogs stay public-read by ADR-0012. This screen is a different product, not a
/// privacy fix.
class PawPackChatsScreen extends ConsumerWidget {
  const PawPackChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final rooms = ref.watch(chatRoomsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Paw Pack Chats'),
        actions: [
          IconButton(
            tooltip: 'House rules',
            icon: const Icon(Icons.favorite_outline_rounded),
            onPressed: () => context.push('/chats/house-rules'),
          ),
        ],
      ),
      body: SafeArea(
        child: rooms.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => const _ChatMessageState(
            emoji: '🌧️',
            title: "Couldn't fetch the packs",
            subtitle: 'Check your connection and try again.',
          ),
          data: (list) {
            if (list.isEmpty) {
              return const _ChatMessageState(
                emoji: '🏗️',
                title: 'No packs yet',
                subtitle:
                    'Chat rooms are seeded by the maintainer — none have been '
                    'set up on this project yet.',
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
              children: [
                Text('Find your pack', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Chat with people looking after the same kind of dog as you.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: AppColors.mocha),
                ),
                const SizedBox(height: AppSpace.l),
                for (final room in list) ...[
                  _RoomCard(room: room),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: AppSpace.s),
                const _HouseRulesNote(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.room});

  final ChatRoom room;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: kCozyShadow,
      ),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/chats/${room.id}'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: const BoxDecoration(
                    color: AppColors.sageSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(room.emoji,
                      style: const TextStyle(fontSize: 26)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(room.name, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        room.description,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: AppColors.mocha),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.mocha),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HouseRulesNote extends StatelessWidget {
  const _HouseRulesNote();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.honeySoft,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          const Text('🐾', style: TextStyle(fontSize: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Be kind, and never tell someone a street dog is safe to '
              'approach — you can’t know that for them.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.cocoa,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatMessageState extends StatelessWidget {
  const _ChatMessageState({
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
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleLarge),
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
