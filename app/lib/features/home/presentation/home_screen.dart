import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';

/// HOME (S-04). The hub a signed-in stranger lands on: scan a dog they've met,
/// register a new one, or browse the community of registered dogs.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dogCount = ref.watch(dogsProvider).maybeWhen(
          data: (dogs) => dogs.length,
          orElse: () => null,
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('PawID'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () =>
                ref.read(authControllerProvider.notifier).signOut(),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text('Every dog, someone', style: theme.textTheme.headlineSmall),
            Text(
              'Give a community dog a lasting identity — or find out who you just met.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            _ActionCard(
              icon: Icons.center_focus_strong,
              color: scheme.primary,
              title: 'Scan a dog',
              subtitle: 'Point, capture, and see if we know them.',
              onTap: () => context.push('/scan'),
            ),
            const SizedBox(height: 14),
            _ActionCard(
              icon: Icons.add_a_photo_outlined,
              color: scheme.tertiary,
              title: 'Register a dog',
              subtitle: 'Add a new dog to the community.',
              onTap: () => context.push('/register'),
            ),
            const SizedBox(height: 14),
            _ActionCard(
              icon: Icons.pets,
              color: scheme.secondary,
              title: 'Community dogs',
              subtitle: dogCount == null
                  ? 'Browse registered dogs.'
                  : '$dogCount registered so far.',
              onTap: () => context.push('/my-dogs'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: color.withValues(alpha: 0.16),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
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
