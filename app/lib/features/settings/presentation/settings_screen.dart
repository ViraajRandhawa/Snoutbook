import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/env/app_env.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../auth/application/auth_controller.dart';

/// SETTINGS (S-11, F014-T1). Identity, display-name editing, sign out, version,
/// the safety disclaimer and privacy links — and the entry to account deletion.
///
/// Both stores require account deletion to be reachable *inside* the app, not
/// only by emailing support (Play "Data deletion" policy; Apple Guideline
/// 5.1.1(v)). This screen is that route.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [
          _Section(
            title: 'You',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user?.displayName ?? 'Not signed in',
                  style: text.titleMedium,
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  'This is the name shown on friends you introduce.',
                  style: text.bodySmall?.copyWith(color: AppColors.mocha),
                ),
                const SizedBox(height: AppSpace.s),
                OutlinedButton.icon(
                  onPressed: user == null
                      ? null
                      : () => _editDisplayName(context, ref, user.displayName),
                  icon: const Icon(Icons.edit_rounded, size: 18),
                  label: const Text('Change name'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.m),
          _Section(
            // KEPT ON PURPOSE when the "unvalidated AI" banner was removed for
            // release (2026-08-01). That one was a *testing* disclaimer about
            // unfinished software; this is a *safety* notice about rabies and
            // about dogs that bite when startled. Its tone is now warm, but
            // every fact in it stays — none of this stops being true because
            // the app ships. Removing it would also be a poor answer to Apple's
            // and Google's health-and-safety review questions.
            title: 'Saying hello safely',
            child: Text(
              'Our tips are friendly general guidance, not veterinary or '
              'medical advice. Give someone space if they’re eating, sleeping, '
              'hurt, or with puppies — that’s when even the softest pup wants '
              'to be left alone. If you’re bitten or scratched, wash it well '
              'and see a doctor; in India, head to the nearest anti-rabies '
              'clinic straight away.',
              style: text.bodySmall?.copyWith(color: AppColors.mocha),
            ),
          ),
          const SizedBox(height: AppSpace.m),
          _Section(
            title: 'Your data',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'We keep only a rough area (about 5 km), never your precise '
                  'location, and photos have their EXIF data stripped on your '
                  'phone before they go anywhere.',
                  style: text.bodySmall?.copyWith(color: AppColors.mocha),
                ),
                const SizedBox(height: AppSpace.s),
                TextButton(
                  onPressed: () => context.push('/settings/delete-account'),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                  ),
                  child: const Text('Delete my account'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.m),
          FilledButton.tonalIcon(
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign out'),
          ),
          const SizedBox(height: AppSpace.l),
          Center(
            child: Text(
              'Snoutbook $kAppVersion',
              style: text.bodySmall?.copyWith(color: AppColors.mocha),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editDisplayName(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final controller = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: 'e.g. Priya'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == current) return;
    final uid = ref.read(authControllerProvider).value?.uid;
    if (uid == null) return;
    // Auth profile first, then the Firestore mirror that attribution reads.
    await ref.read(authRepositoryProvider).updateDisplayName(name);
    await ref.read(userRepositoryProvider).updateDisplayName(uid, name);
    ref.invalidate(authControllerProvider);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.m),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: kCozyShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: AppSpace.s),
          child,
        ],
      ),
    );
  }
}
