import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/dogs/dog.dart';
import '../application/my_dogs_providers.dart';

/// MY DOGS (S-09). Dogs **this user registered** — nobody else's.
///
/// Was "Community dogs", a browse-all directory of every registered dog. That
/// was drift from scope-v1's "My Dogs (registered by me)" and the owner read it
/// as a privacy problem; ADR-0018 removed it.
///
/// Worth knowing before "fixing" this screen: narrowing the list did **not**
/// make dog data private. Dogs are public-read by ADR-0012 and still reachable
/// by scan or direct link — that's the product's premise, not an oversight.
class MyDogsScreen extends ConsumerWidget {
  const MyDogsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dogs = ref.watch(myDogsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('My dogs')),
      body: dogs.when(
        loading: () => ListView(
          padding: const EdgeInsets.all(AppSpace.l),
          children: const [
            SkeletonBlock(height: 72, radius: AppRadius.card),
            SizedBox(height: 12),
            SkeletonBlock(height: 72, radius: AppRadius.card),
            SizedBox(height: 12),
            SkeletonBlock(height: 72, radius: AppRadius.card),
          ],
        ),
        error: (e, _) => const _Message(
          emoji: '🌧️',
          title: 'Sorry, we couldn’t load your dogs',
          subtitle: 'Check your connection and try again.',
        ),
        data: (list) {
          if (list.isEmpty) {
            return _Message(
              emoji: '🐕',
              title: 'No dogs yet',
              subtitle: 'Dogs you register will show up here.',
              action: FilledButton.icon(
                onPressed: () => context.go('/register'),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Register a dog'),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(AppSpace.l),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) => _DogTile(dog: list[i]),
          );
        },
      ),
    );
  }
}

class _DogTile extends StatelessWidget {
  const _DogTile({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = [
      if (dog.ageBand != 'unknown') dog.ageBand,
      if (dog.sex != 'unknown') dog.sex,
      if (dog.areaLabel != null && dog.areaLabel!.isNotEmpty) dog.areaLabel!,
    ].join(' · ');

    // No card: a flat row on the screen, split from its neighbours by a divider.
    return InkWell(
      onTap: () => context.push('/dog/${dog.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                DogPhoto(dog: dog, size: 64, borderRadius: 18),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(dog.name, style: theme.textTheme.titleMedium),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.mocha),
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.mocha),
              ],
            ),
          ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.emoji,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final String emoji;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 56)),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style:
                  theme.textTheme.bodyMedium?.copyWith(color: AppColors.mocha),
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpace.l),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
