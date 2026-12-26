import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/images/pick_failed.dart';
import '../../../core/widgets/inset_group.dart';
import '../../../core/widgets/message_stays.dart';
import '../../../core/widgets/spring_sheet.dart';
import '../../../data/auth/app_user.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../../../data/users/avatar_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../board/presentation/board_widgets.dart' show InitialDisc;
import '../../comments/presentation/report_sheet.dart';
import '../../shell/application/one_question.dart';
import '../application/avatar_controller.dart';
import 'user_avatar.dart';

/// Settings' "Profile photo" row: the photo (or initial), tap to change it.
class AvatarRow extends ConsumerWidget {
  const AvatarRow({super.key, required this.user});

  final AppUser user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(avatarEditProvider.select((e) => e.busy));
    final has = ref.watch(hasAvatarProvider(user.uid));
    return InsetRow(
      key: const Key('settings-photo'),
      label: 'Profile photo',
      detail: busy ? 'Saving…' : (has ? 'Change' : 'Add'),
      leading: UserAvatar(
        uid: user.uid,
        size: 32,
        showBusy: true,
        fallback: InitialDisc(name: user.name ?? '', size: 32),
      ),
      onTap: busy ? null : () => unawaited(showAvatarActions(context)),
    );
  }
}

/// Use Google photo · Choose photo · Take photo · Remove photo.
Future<void> showAvatarActions(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final uid = container.read(currentUserProvider)?.uid;
  if (uid == null) return;
  final google = container.read(googlePhotoUrlProvider) != null;
  final has = container.read(hasAvatarProvider(uid));
  final action = await showCupertinoModalPopup<String>(
    context: context,
    builder: (context) {
      CupertinoActionSheetAction item(String key, String label, {bool destructive = false}) =>
          CupertinoActionSheetAction(
            key: Key('avatar-$key'),
            isDestructiveAction: destructive,
            onPressed: () => Navigator.of(context).pop(key),
            child: Text(label),
          );
      return CupertinoActionSheet(
        actions: [
          if (google) item('google', 'Use Google photo'),
          item('library', 'Choose photo'),
          item('camera', 'Take photo'),
          if (has) item('remove', 'Remove photo', destructive: true),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  await runAvatarAction(context, action);
}

/// Does [action] (`google`, `library`, `camera` or `remove`), and says so
/// when it fails, with Retry for an upload that may work a second time.
Future<void> runAvatarAction(BuildContext context, String action) async =>
    (await _chosen(context, action))?.call();

/// Lets the person pick the photo, when [action] needs one, and returns what is
/// left to do without them: the upload or the removal. Null: nothing.
Future<Future<void> Function()?> _chosen(BuildContext context, String action) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final edit = container.read(avatarEditProvider.notifier);
  Future<void> tell(Future<String?> change) async {
    final error = await change;
    if (error != null) _tell(messenger, container, error);
  }

  switch (action) {
    case 'remove':
      return () => tell(edit.remove());
    case 'google':
      final url = container.read(googlePhotoUrlProvider);
      if (url == null) return null;
      final fetch = container.read(googlePhotoFetchProvider);
      return () => tell(edit.set(() => fetch(url)));
    case 'library' || 'camera':
      final Uint8List? bytes;
      try {
        bytes = await container.read(imageCaptureProvider)(
            action == 'camera' ? ImageSource.camera : ImageSource.gallery);
      } on Object catch (e) {
        // Not behind an older "didn't upload" bar, which stays until closed.
        messenger?.hideCurrentSnackBar();
        // Until it is gone: the next question would open over it.
        await messenger?.showSnackBar(SnackBar(content: Text(pickFailedText(e)))).closed;
        return null;
      }
      if (bytes == null) return null;
      final photo = bytes; // not null here, which the closure can't tell
      return () => tell(edit.set(() async => photo));
    default:
      return null;
  }
}

void _tell(ScaffoldMessengerState? messenger, ProviderContainer container, String error) {
  if (messenger == null) return;
  final canRetry = container.read(avatarEditProvider).retry != null;
  messenger.showSnackBar(SnackBar(
    content: Text(error),
    persist: canRetry && messageStays(messenger),
    action: canRetry
        ? SnackBarAction(
            key: const Key('avatar-retry'),
            label: 'Retry',
            onPressed: () => unawaited(() async {
              final again = await container.read(avatarEditProvider.notifier).retry();
              if (again != null) _tell(messenger, container, again);
            }()),
          )
        : null,
  ));
}

/// The SharedPreferences key that says [uid] was asked to add a photo.
String avatarPromptKey(String uid) => 'avatar_prompt_$uid';

/// Asks people without a profile photo, once ever, after they sign in or open
/// the app: "Add a profile photo?" [Use Google photo] [Choose photo]
/// [Not now]. Never asked again, whatever they chose; Settings has the rest.
class AvatarGate extends ConsumerStatefulWidget {
  const AvatarGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AvatarGate> createState() => _AvatarGateState();
}

class _AvatarGateState extends ConsumerState<AvatarGate> {
  String? _checked;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    // Not before the 18+ step, which the account sheet asks with this shell
    // still mounted under it.
    final adult = user != null &&
        ref.watch(ageConfirmedProvider(user.uid)).value == true;
    if (user != null && adult && user.uid != _checked) {
      _checked = user.uid;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_check(user)));
    }
    return widget.child;
  }

  Future<void> _check(AppUser user) async {
    final repo = ref.read(avatarRepositoryProvider);
    // Someone still without a name is being asked for one: next time.
    if (!repo.supported || user.name == null) return;
    final asked = avatarPromptKey(user.uid);
    Future<void> Function()? change;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(asked) == true) return;
      final path = await repo.pathOf(user.uid);
      if (!mounted || ref.read(currentUserProvider)?.uid != user.uid) return;
      if (path != null || ref.read(hasAvatarProvider(user.uid))) {
        await prefs.setBool(asked, true);
        return;
      }
      await ref.read(oneQuestionProvider).ask(() async {
        if (!mounted || ref.read(currentUserProvider)?.uid != user.uid) return;
        if (prefs.getBool(asked) == true) return;
        await prefs.setBool(asked, true);
        if (!mounted) return;
        final choice = await showAvatarPrompt(context,
            google: ref.read(googlePhotoUrlProvider) != null);
        if (choice == null || !mounted) return;
        change = await _chosen(context, choice);
      });
    } on Object {
      return; // never asked beats asked every launch
    }
    await change?.call();
  }
}

/// The one-time prompt; returns `google`, `library` or null (Not now).
Future<String?> showAvatarPrompt(BuildContext context, {required bool google}) =>
    showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        key: const Key('avatar-prompt'),
        title: const Text('Add a profile photo?'),
        content: const Text(
            'It shows next to your name: on the dogs you register and on the board.'),
        actions: [
          TextButton(
            key: const Key('avatar-prompt-later'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Not now'),
          ),
          TextButton(
            key: const Key('avatar-prompt-choose'),
            onPressed: () => Navigator.of(context).pop('library'),
            child: const Text('Choose photo'),
          ),
          if (google)
            TextButton(
              key: const Key('avatar-prompt-google'),
              onPressed: () => Navigator.of(context).pop('google'),
              child: const Text('Use Google photo'),
            ),
        ],
      ),
    );

/// Someone's profile photo, large, seen from a dog's page; signed-in people
/// other than its owner may report it.
Future<void> showAvatarViewer(BuildContext context,
    {required String uid, required String name, required String dogId}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final me = container.read(currentUserProvider)?.uid;
  return showSpringSheet<void>(
    context: context,
    builder: (sheetContext, _) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(
                uid: uid, size: 160, fallback: InitialDisc(name: name, size: 160)),
            const SizedBox(height: 12),
            Text(name, style: Theme.of(sheetContext).textTheme.titleMedium),
            if (me != null && me != uid)
              TextButton(
                key: const Key('avatar-report'),
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(reportWithReason(context, (reason) async {
                    try {
                      await container
                          .read(avatarRepositoryProvider)
                          .report(dogId: dogId, reason: reason);
                      return true;
                    } on Object {
                      return false;
                    }
                  }));
                },
                child: const Text('Report photo'),
              ),
          ],
        ),
      ),
    ),
  );
}
