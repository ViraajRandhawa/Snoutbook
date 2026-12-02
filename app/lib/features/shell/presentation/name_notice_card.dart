import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/board/board_repository.dart';
import '../../auth/application/auth_controller.dart';

/// The words, from round 7 (General's safeguard; not a choice to hide again).
const kNameNoticeText =
    'Your name now shows on the leaderboard. Change it in Settings.';

String nameNoticeSeenKey(String uid) => 'boardNameNoticeSeen.$uid';

/// Whether [uid] already closed the notice on this phone.
final nameNoticeSeenProvider =
    FutureProvider.autoDispose.family<bool, String>((ref, uid) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(nameNoticeSeenKey(uid)) == true;
  } on Object {
    return false;
  }
});

/// Tells someone who had hidden their name on the pack board, once, that
/// round 7 shows everyone's (`scores/{uid}.hadHiddenName`, set by the
/// migration). Sits above the bottom menu until "OK"; blocks nothing.
class NameNoticeCard extends ConsumerWidget {
  const NameNoticeCard({super.key, this.onOpenSettings});

  /// Takes the person to where their name is changed.
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    if (uid == null) return const SizedBox.shrink();
    final had = ref.watch(
        myScoreProvider(uid).select((s) => s.value?.hadHiddenName ?? false));
    if (!had) return const SizedBox.shrink();
    if (ref.watch(nameNoticeSeenProvider(uid)).value != false) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    Future<void> close() async {
      try {
        await (await SharedPreferences.getInstance())
            .setBool(nameNoticeSeenKey(uid), true);
      } on Object {
        // Seeing it once more is harmless.
      }
      ref.invalidate(nameNoticeSeenProvider(uid));
    }

    return DecoratedBox(
      key: const Key('name-notice'),
      decoration: BoxDecoration(
        color: t.raised,
        border: Border(top: BorderSide(color: t.ink, width: 1.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpace.m, AppSpace.s, AppSpace.s, AppSpace.s),
        child: Row(
          children: [
            Expanded(
              child: Text(kNameNoticeText,
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
            if (onOpenSettings != null)
              TextButton(
                onPressed: () {
                  close();
                  onOpenSettings!();
                },
                child: const Text('Settings'),
              ),
            TextButton(onPressed: close, child: const Text('OK')),
          ],
        ),
      ),
    );
  }
}
