import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/inset_group.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../core/widgets/message_stays.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/notebook/pencil_paw.dart';
import '../../../core/widgets/toggle_row.dart';
import '../../auth/application/auth_controller.dart';
import '../application/push_service.dart';
import '../../../core/widgets/busy.dart';

/// What to say when the phone has notifications off for Snoutbook.
const kPushRefused =
    'Notifications are off for Snoutbook in your phone’s settings.';

/// Opens the phone's notification settings for Snoutbook (a provider so
/// tests can see it called).
final openNotificationSettingsProvider = Provider<Future<void> Function()>(
  (ref) => () => AppSettings.openAppSettings(type: AppSettingsType.notification),
);

/// Settings: one switch for each kind of notification (round 7). The labels
/// say what each one is; no state line under them (R9-5). While the phone
/// hasn't allowed notifications, one pencil "Allow notifications" button sits
/// above the switches: the phone's prompt, or its settings once it won't ask
/// again (General, 2026-12-06). It goes once they're allowed.
class PushSettingsSection extends ConsumerStatefulWidget {
  const PushSettingsSection({super.key});

  @override
  ConsumerState<PushSettingsSection> createState() =>
      _PushSettingsSectionState();
}

class _PushSettingsSectionState extends ConsumerState<PushSettingsSection> {
  bool _busy = false;
  bool _allowing = false;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the phone's settings: maybe allowed now.
    _lifecycle = AppLifecycleListener(onResume: () {
      ref.invalidate(pushAllowedProvider);
      ref.invalidate(pushSyncProvider);
      final uid = ref.read(currentUserProvider)?.uid;
      if (uid != null) ref.invalidate(pushExtraKindsProvider(uid));
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _set(String uid, PushKinds next) async {
    setState(() => _busy = true);
    bool? saved;
    try {
      saved = await ref.read(pushServiceProvider).choose(uid, next);
    } on Object {
      // The switch shows what was saved.
    }
    ref.invalidate(pushKindsProvider(uid));
    ref.invalidate(pushAskedProvider(uid));
    ref.invalidate(pushAllowedProvider);
    if (!mounted) return;
    setState(() => _busy = false);
    // A switch that snaps back says why, and where to change it (L18).
    final messenger = ScaffoldMessenger.of(context);
    if (saved == false) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
        content: const Text(kPushRefused),
        persist: messageStays(messenger),
        action: SnackBarAction(
          label: 'Settings',
          onPressed: () => unawaited(ref.read(openNotificationSettingsProvider)()),
        ),
      ));
    } else if (saved == null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('Couldn’t save that. Try again.')));
    }
  }

  Future<void> _setExtra(String uid, PushExtraKinds next) async {
    setState(() => _busy = true);
    bool? saved;
    try {
      saved = await ref.read(pushServiceProvider).chooseExtra(uid, next);
    } on Object {
      // The switch shows what was saved.
    }
    ref.invalidate(pushExtraKindsProvider(uid));
    ref.invalidate(pushAllowedProvider);
    if (!mounted) return;
    setState(() => _busy = false);
    final messenger = ScaffoldMessenger.of(context);
    if (saved == false) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: const Text(kPushRefused),
          persist: messageStays(messenger),
          action: SnackBarAction(
            label: 'Settings',
            onPressed: () =>
                unawaited(ref.read(openNotificationSettingsProvider)()),
          ),
        ));
    } else if (saved == null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          content: Text('Couldn’t save that. Try again.')));
    }
  }

  Future<void> _allow(String uid) async {
    setState(() => _allowing = true);
    bool? ok;
    try {
      ok = await ref.read(pushServiceProvider).allow(uid);
    } on Object {
      ok = false;
    }
    if (!mounted) return;
    if (ok == null) await ref.read(openNotificationSettingsProvider)();
    if (!mounted) return;
    ref.invalidate(pushAllowedProvider);
    ref.invalidate(pushExtraKindsProvider(uid));
    setState(() => _allowing = false);
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null) return const SizedBox.shrink();
    final push = ref.watch(pushServiceProvider);
    final kinds = ref.watch(pushKindsProvider(uid));
    final extra = ref.watch(pushExtraKindsProvider(uid));
    final k = kinds.value ?? kPushOff;
    final e = extra.value ?? kPushExtraOff;
    final busy = _busy || kinds.isLoading || extra.isLoading;
    final canChange = push.available;
    final allowed = canChange ? ref.watch(pushAllowedProvider).value : true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (allowed == false) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _AllowButton(
              onPressed: _allowing ? null : () => _allow(uid),
            ),
          ),
          const SizedBox(height: AppSpace.m),
        ],
        ToggleRow(
          switchKey: const Key('push-nearNew'),
          label: 'New dogs near you',
          value: k.nearNew,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: v, nearSeen: k.nearSeen, dogScanned: k.dogScanned))
              : null,
        ),
        ToggleRow(
          switchKey: const Key('push-nearSeen'),
          label: 'Dogs seen near you',
          value: k.nearSeen,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: k.nearNew, nearSeen: v, dogScanned: k.dogScanned))
              : null,
        ),
        ToggleRow(
          switchKey: const Key('push-dogScanned'),
          label: 'Your dog was scanned',
          value: k.dogScanned,
          busy: busy,
          onChanged: canChange
              ? (v) => _set(uid,
                  (nearNew: k.nearNew, nearSeen: k.nearSeen, dogScanned: v))
              : null,
        ),
        if (push.extras) ...[
          ToggleRow(
            switchKey: const Key('push-comments'),
            label: 'Notes and replies',
            value: e.comments,
            busy: busy,
            onChanged: canChange
                ? (v) => _setExtra(uid, (comments: v, weekly: e.weekly))
                : null,
          ),
          ToggleRow(
            switchKey: const Key('push-weekly'),
            label: 'Weekly recap and check-ins',
            value: e.weekly,
            busy: busy,
            onChanged: canChange
                ? (v) => _setExtra(uid, (comments: e.comments, weekly: v))
                : null,
          ),
        ],
      ],
    );
  }
}

/// Settings -> Dog updates: its own page for the notification switches.
class NotificationsSettingsScreen extends StatelessWidget {
  const NotificationsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return LargeTitleScaffold(
      title: 'Dog updates',
      slivers: [
        SliverList.list(
          children: const [
            InsetGroup(
              seed: 'notifications',
              padRows: true,
              children: [PushSettingsSection()],
            ),
          ],
        ),
      ],
    );
  }
}

/// "Allow notifications", drawn in pencil like the rest of the notebook.
class _AllowButton extends StatelessWidget {
  const _AllowButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return PencilBorder(
      seed: 'push-allow',
      color: t.ink,
      child: TextButton(
        key: const Key('push-allow'),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: t.ink,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: const StadiumBorder(),
        ),
        child: const Text('Allow notifications'),
      ),
    );
  }
}

/// Asks once, on the map, My dogs and Dogs near you (12-16: new accounts
/// rarely opened Near you, so they never registered for push), whether to turn notifications on. On iOS
/// nothing is asked of the phone until the person says yes here (Android 12
/// and older allow push without asking, so the all-on default applies there).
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
        ok = await push.choose(uid, kPushAll, optIn: true);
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
      // Raised paper in a pencil loop, a paw doodle by the question (R9-10,
      // handdrawn.html "First run: the notifications ask").
      child: CustomPaint(
        key: const Key('push-opt-in'),
        foregroundPainter: PencilPainter(
          seed: 'push-ask',
          color: t.ink,
          shape: PencilShape.rect,
          radius: 12,
          width: 1.5,
          amp: 1,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.raised,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.m, AppSpace.m, AppSpace.s, AppSpace.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const PencilPaw(size: 32, seed: 'push-ask'),
                    const SizedBox(width: AppSpace.s),
                    Expanded(
                      child: Text('Hear about dogs near you?',
                          style: text.titleMedium),
                    ),
                  ],
                ),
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
                    AsyncButton.filled(
                      buttonKey: const Key('push-opt-in-yes'),
                      onPressed: _busy ? null : () => _answer(uid, yes: true),
                      child: const Text('Turn on'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
