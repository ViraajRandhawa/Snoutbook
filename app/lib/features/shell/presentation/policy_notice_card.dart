import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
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
  'A checked photo is kept to teach Snoutbook to recognise dogs, unless you '
      'turn that off. The switch is in Settings and on the pick screen.',
];

/// The row's title (G4).
const kPolicyNoticeTitle = 'Privacy Policy updated';

/// The one line the small card shows. DRAFT for Vortex, not approved.
const kPolicyNoticeShort = 'What we keep when you pick a dog, and for how long.';

/// Tells a signed-in person, once, that the Privacy Policy changed (clause
/// 19.1). Round 8 (G4): the top row of Settings, with a dot on You and the
/// gear until they tap "OK"; nothing covers the app. Tapping it shows what
/// changed.
class PolicyNoticeCard extends ConsumerStatefulWidget {
  const PolicyNoticeCard({super.key});

  @override
  ConsumerState<PolicyNoticeCard> createState() => _PolicyNoticeCardState();
}

class _PolicyNoticeCardState extends ConsumerState<PolicyNoticeCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null || !ref.watch(policyNoticeProvider)) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: t.inkMuted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.m, 22, AppSpace.m, 0),
      child: DecoratedBox(
        key: const Key('policy-row'),
        decoration: BoxDecoration(
          color: t.raised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: t.rule, width: 0.5),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                expanded: _open,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _open = !_open),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.m, AppSpace.s, AppSpace.m, 0),
                    child: Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          margin: const EdgeInsets.only(right: AppSpace.s),
                          decoration: BoxDecoration(
                              color: t.tomato, shape: BoxShape.circle),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(kPolicyNoticeTitle,
                                  style: text.titleMedium),
                              Text(kPolicyNoticeShort, style: small),
                            ],
                          ),
                        ),
                        Icon(
                          _open
                              ? PhosphorIcons.caretDown()
                              : PhosphorIcons.caretUp(),
                          size: 20,
                          color: t.ink,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_open)
                for (final line in kPolicyNoticeLines)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.m, AppSpace.s, AppSpace.m, 0),
                    child: Text(line, style: small),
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
