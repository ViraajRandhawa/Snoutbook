import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../my_dogs/application/my_dogs_providers.dart';

/// HOME (S-04). The hub: scan a dog you've met, register a new one, talk to
/// your pack, or look back at the dogs you've registered.
///
/// [Principle 3](docs/01-product/product-principles.md) governs this screen —
/// the scan is the product, so it gets the hero and everything else is a peer
/// below it. Chat is deliberately *not* the first thing you see (ADR-0018).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  Widget build(BuildContext context) {
    final myDogCount = ref.watch(myDogsProvider).maybeWhen(
          data: (dogs) => dogs.length,
          orElse: () => null,
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Snoutbook'),
        actions: [
          // Settings replaces the bare sign-out button: sign out still lives
          // there, alongside the account deletion both stores require to be
          // reachable in-app (F-014).
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
          children: [
            const _ScanHero(),
            const SizedBox(height: 14),
            _ActionCard(
              icon: Icons.favorite_rounded,
              color: AppColors.blush,
              background: AppColors.blushSoft,
              title: 'Register a dog',
              onTap: () => context.push('/register'),
            ),
            const SizedBox(height: 12),
            _ActionCard(
              icon: Icons.chat_bubble_rounded,
              color: AppColors.sage,
              background: AppColors.sageSoft,
              title: 'Paw Pack Chats',
              subtitle: 'Chat with the neighbours who look out for them too.',
              onTap: () => context.push('/chats'),
            ),
            const SizedBox(height: 12),
            _ActionCard(
              icon: Icons.pets_rounded,
              color: AppColors.honey,
              background: AppColors.honeySoft,
              title: 'My dogs',
              subtitle: myDogCount == null
                  ? null
                  : myDogCount == 1
                      ? '1 dog'
                      : '$myDogCount dogs',
              onTap: () => context.push('/my-dogs'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The scan entry point, sized to match its importance: one tap from app open,
/// impossible to miss (Principle 3).
class _ScanHero extends StatelessWidget {
  const _ScanHero();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: kCozyShadow,
      ),
      child: Material(
        color: AppColors.honey,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/scan'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
            child: Row(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.center_focus_strong_rounded,
                      color: Colors.white, size: 30),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Scan a dog',
                        style: theme.textTheme.titleLarge
                            ?.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'See if it’s already registered.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.92),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.color,
    required this.background,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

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
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration:
                      BoxDecoration(color: background, shape: BoxShape.circle),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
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
        ),
      ),
    );
  }
}
