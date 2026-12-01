import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/legal/legal_links.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../auth/application/auth_controller.dart';
import '../application/policy_notice.dart';

/// What changed. DRAFT for Vortex, not approved.
const kPolicyNoticeLines = [
  'When you pick a dog after a scan, the part of the photo with the dog is '
      'kept until the pick is checked, for up to 30 days. A record of the scan '
      'is kept for 24 hours and deleted within about a day after that.',
  'Your picks don’t teach Snoutbook unless you turn that on. If you do, a '
      'checked photo is kept to teach it.',
];

/// Tells a signed-in person, once, that the Privacy Policy changed (clause
/// 19.1). Sits above the bottom menu until they tap "OK"; nothing is blocked.
class PolicyNoticeCard extends ConsumerWidget {
  const PolicyNoticeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null || !ref.watch(policyNoticeProvider)) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.raised,
        border: Border(top: BorderSide(color: t.ink, width: 1.5)),
      ),
      child: ConstrainedBox(
        // Large text scrolls rather than covering the screen.
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.m, AppSpace.m, AppSpace.m, AppSpace.s),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text('Our Privacy Policy has changed',
                    style: text.titleMedium),
              ),
              for (final line in kPolicyNoticeLines)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.s),
                  child: Text(line,
                      style: text.bodySmall?.copyWith(color: t.inkMuted)),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => openLink(context, ref, kPrivacyPolicyUrl,
                        fallback: kPrivacyPolicyUrl.toString()),
                    child: const Text('Read the Privacy Policy'),
                  ),
                  TextButton(
                    onPressed: () =>
                        ref.read(policyNoticeProvider.notifier).seen(uid),
                    child: const Text('OK'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
