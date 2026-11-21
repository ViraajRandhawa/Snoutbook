import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/env/app_env.dart';
import '../../../core/legal/legal_links.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../board/presentation/pack_board_section.dart';

/// SETTINGS (S-11, F014-T1). Identity, display-name editing, sign out, version,
/// the safety disclaimer, the privacy policy, terms and Grievance Officer
/// links — and the entry to account deletion.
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
          // The pack board (ADR-0031) leads the You tab.
          if (user != null) ...[
            PackBoardSection(uid: user.uid),
            const SizedBox(height: AppSpace.l),
          ],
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
                  'Others see this on dogs you register.',
                  style: text.bodySmall?.copyWith(color: context.snout.inkMuted),
                ),
                const SizedBox(height: AppSpace.s),
                OutlinedButton.icon(
                  onPressed: user == null
                      ? null
                      : () => _editDisplayName(context, ref, user.displayName),
                  icon: Icon(PhosphorIcons.pencilSimple(), size: 18),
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
            // about dogs that bite when startled. It is worded plainly, and
            // every fact in it stays — none of this stops being true because
            // the app ships. Removing it would also be a poor answer to Apple's
            // and Google's health-and-safety review questions.
            title: 'Safety',
            child: Text(
              'The tips in Snoutbook are general guidance, not veterinary or '
              'medical advice. Please give a dog space if they’re eating, '
              'sleeping, hurt or with puppies. If you’re bitten or scratched, wash the '
              'wound well and go to an anti-rabies clinic or a doctor straight '
              'away.',
              style: text.bodySmall?.copyWith(color: context.snout.inkMuted),
            ),
          ),
          const SizedBox(height: AppSpace.m),
          _Section(
            title: 'Your data',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'We never keep your exact location. A dog gets a rough '
                  'area (about 5 km). On the map, a dog shows at the spot '
                  'its person pins, with a 200 m circle around it; a pet '
                  'only if you choose, and you can pin a park instead of '
                  'home. Location data is removed from '
                  'photos on your phone before upload.',
                  style: text.bodySmall?.copyWith(color: context.snout.inkMuted),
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
          // Apple 5.1.1(i) wants the privacy policy reachable inside the app;
          // the IT Rules 2021 want the Grievance Officer's contact published.
          _Section(
            title: 'Rules and complaints',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LinkRow(
                  icon: PhosphorIcons.lock(),
                  label: 'Privacy policy',
                  onTap: () => openLink(context, ref, kPrivacyPolicyUrl,
                      fallback: kPrivacyPolicyUrl.toString()),
                ),
                _LinkRow(
                  icon: PhosphorIcons.info(),
                  label: 'Terms of use',
                  onTap: () => openLink(context, ref, kTermsUrl,
                      fallback: kTermsUrl.toString()),
                ),
                _LinkRow(
                  icon: PhosphorIcons.envelope(),
                  label: 'Grievance contact',
                  detail: kGrievanceEmail,
                  onTap: () => openLink(context, ref, kGrievanceMailUri,
                      fallback: 'Write to $kGrievanceEmail'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.m),
          FilledButton.tonalIcon(
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: Icon(PhosphorIcons.signOut()),
            label: const Text('Sign out'),
          ),
          const SizedBox(height: AppSpace.l),
          Center(
            child: Text(
              'Snoutbook $kAppVersion',
              style: text.bodySmall?.copyWith(color: context.snout.inkMuted),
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

/// One tappable line in a ledger section: icon, label, an optional detail
/// under it, and a caret.
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
        child: Row(
          children: [
            Icon(icon, size: 20, color: t.ink),
            const SizedBox(width: AppSpace.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: text.bodyLarge),
                  if (detail != null)
                    Text(detail!,
                        style: text.bodySmall?.copyWith(color: t.inkMuted)),
                ],
              ),
            ),
            Icon(PhosphorIcons.caretRight(), size: 16, color: t.inkMuted),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    // A ledger section: a 1 pt ink rule over a mono section head, no card.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ink, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(),
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: t.inkMuted)),
          const SizedBox(height: AppSpace.s),
          child,
        ],
      ),
    );
  }
}
