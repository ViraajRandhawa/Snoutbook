import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/dog_photo.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';

/// COMMUNITY / MY DOGS (S-09). The live list of registered dogs, straight from
/// Firestore via `dogsProvider` — the `AsyncValue` gives loading/error/empty for
/// free (ADR-0016).
class MyDogsScreen extends ConsumerWidget {
  const MyDogsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dogs = ref.watch(dogsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Community dogs')),
      body: dogs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const _Message(
          icon: Icons.cloud_off,
          title: "Couldn't load dogs",
          subtitle: 'Check your connection and try again.',
        ),
        data: (list) {
          if (list.isEmpty) {
            return const _Message(
              icon: Icons.pets,
              title: 'No dogs yet',
              subtitle: 'Register the first one from the home screen.',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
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

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: () => context.push('/dog/${dog.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              DogPhoto(dog: dog, size: 64, borderRadius: 12),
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
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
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
            Icon(icon, size: 56, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
