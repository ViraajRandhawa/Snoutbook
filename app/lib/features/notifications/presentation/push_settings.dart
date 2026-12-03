import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/toggle_row.dart';
import '../../auth/application/auth_controller.dart';
import '../application/push_service.dart';

/// What to say when the phone has notifications off for Snoutbook.
const kPushRefused =
    'Notifications are off for Snoutbook in your phone’s settings.';

/// Settings: one switch for each kind of notification (round 7).
class PushSettingsSection extends ConsumerStatefulWidget {
  const PushSettingsSection({super.key});

  @override
  ConsumerState<PushSettingsSection> createState() =>
      _PushSettingsSectionState();
}

class _PushSettingsSectionState extends ConsumerState<PushSettingsSection> {
  bool _busy = false;
  bool _refused = false;

  Future<void> _set(String uid, PushKinds next) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await ref.read(pushServiceProvider).choose(uid, next);
    } on Object {
      ok = false;
    }
    ref.invalidate(pushKindsProvider(uid));
    ref.invalidate(pushAskedProvider(uid));
    if (mounted) {
      setState(() {
        _busy = false;
        _refused = !ok && next.any;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null) return const SizedBox.shrink();
    final push = ref.watch(pushServiceProvider);
    final kinds = ref.watch(pushKindsProvider(uid));
    final k = kinds.value ?? kPushOff;
    final busy = _busy || kinds.isLoading;
    final canChange = push.available;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToggleRow(
          switchKey: const Key('push-nearNew'),
          label: 'New dogs near you',
          onText: 'On: when a dog is added near you',
          offText: 'Off',
          value: k.nearNew,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: v, nearSeen: k.nearSeen, dogScanned: k.dogScanned))
              : null,
        ),
        const SizedBox(height: AppSpace.s),
        ToggleRow(
          switchKey: const Key('push-nearSeen'),
          label: 'Dogs seen near you',
          onText: 'On: when someone spots a dog near you',
          offText: 'Off',
          value: k.nearSeen,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: k.nearNew, nearSeen: v, dogScanned: k.dogScanned))
              : null,
        ),
        const SizedBox(height: AppSpace.s),
        ToggleRow(
          switchKey: const Key('push-dogScanned'),
          label: 'Your dog was scanned',
          onText: 'On: when someone spots your dog',
          offText: 'Off',
          value: k.dogScanned,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: k.nearNew, nearSeen: k.nearSeen, dogScanned: v))
              : null,
        ),
        if (_refused) ...[
          const SizedBox(height: AppSpace.s),
          Text(
            kPushRefused,
            key: const Key('push-refused'),
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: context.snout.inkMuted),
          ),
        ],
      ],
    );
  }
}

/// Asks once, on Dogs near you, whether to turn notifications on. Nothing
/// is asked of the phone until the person says yes here.
class PushOptInCard extends ConsumerStatefulWidget {
  const PushOptInCard({super.key});

  @override
  ConsumerState<PushOptInCard> createState() => _PushOptInCardState();
}

class _PushOptInCardState extends ConsumerState<PushOptInCard> {
  bool _busy = false;

  Future<void> _answer(String uid, {required bool yes}) async {
    setState(() => _busy = true);
    final push = ref.read(pushServiceProvider);
    var ok = true;
    try {
      if (yes) {
        ok = await push.choose(uid, kPushAll);
      }
      await push.markAsked(uid);
    } on Object {
      ok = false;
    }
    ref.invalidate(pushKindsProvider(uid));
    ref.invalidate(pushAskedProvider(uid));
    if (!mounted) return;
    setState(() => _busy = false);
    if (yes && !ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(kPushRefused)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(pushServiceProvider).available) {
      return const SizedBox.shrink();
    }
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null) return const SizedBox.shrink();
    if (ref.watch(pushAskedProvider(uid)).value != false) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.m, AppSpace.s, AppSpace.m, 0),
      child: DecoratedBox(
        key: const Key('push-opt-in'),
        decoration: BoxDecoration(
          color: t.raised,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.ink, width: 1.5),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.m, AppSpace.m, AppSpace.s, AppSpace.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Hear about dogs near you?', style: text.titleMedium),
              const SizedBox(height: AppSpace.xs),
              Text(
                'We’ll tell you when a dog is added or seen near you, and '
                'when someone spots yours. Change it any time in Settings.',
                style: text.bodyMedium?.copyWith(color: t.inkMuted),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('push-opt-in-no'),
                    onPressed: _busy ? null : () => _answer(uid, yes: false),
                    child: const Text('Not now'),
                  ),
                  FilledButton(
                    key: const Key('push-opt-in-yes'),
                    onPressed: _busy ? null : () => _answer(uid, yes: true),
                    child: const Text('Turn on'),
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
