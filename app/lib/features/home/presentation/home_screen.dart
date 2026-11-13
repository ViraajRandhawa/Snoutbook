import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const _hintKey = 'hintSeen.home';

  /// First-run hint (F002-T4): shown until dismissed once, tracked locally —
  /// it's a nicety, not state worth a Firestore field.
  bool _showHint = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && !(prefs.getBool(_hintKey) ?? false)) {
        setState(() => _showHint = true);
      }
    });
  }

  Future<void> _dismissHint() async {
    setState(() => _showHint = false);
    await (await SharedPreferences.getInstance()).setBool(_hintKey, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            Text('Hello, friend 🐾', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'Give a street friend a name that sticks — or find out who you '
              'just met.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: AppColors.mocha, height: 1.4),
            ),
            if (_showHint) ...[
              const SizedBox(height: AppSpace.m),
              _FirstRunHint(onDismiss: _dismissHint),
            ],
            const SizedBox(height: AppSpace.l),
            const _ScanHero(),
            const SizedBox(height: 14),
            _ActionCard(
              icon: Icons.favorite_rounded,
              color: AppColors.blush,
              background: AppColors.blushSoft,
              title: 'Introduce a friend',
              subtitle: 'Give a new pup a name of their own.',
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
              title: 'Friends I’ve named',
              subtitle: myDogCount == null
                  ? 'Everyone you’ve introduced.'
                  : myDogCount == 1
                      ? '1 friend you’ve introduced.'
                      : '$myDogCount friends you’ve introduced.',
              onTap: () => context.push('/my-dogs'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One-time welcome (F002-T4): tells a brand-new person what the two big
/// actions mean, then gets out of the way forever.
class _FirstRunHint extends StatelessWidget {
  const _FirstRunHint({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.sageSoft,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('👋', style: TextStyle(fontSize: 18)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'New here? Just met someone — point the camera and see if we '
              'know them. Know a pup well? Introduce them, so the whole '
              'neighbourhood can too.',
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ),
          IconButton(
            tooltip: 'Got it',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: onDismiss,
          ),
        ],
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
                        'Who’s this?',
                        style: theme.textTheme.titleLarge
                            ?.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Point, hold steady, and see if we’ve met them.',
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
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String title;
  final String subtitle;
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
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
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
