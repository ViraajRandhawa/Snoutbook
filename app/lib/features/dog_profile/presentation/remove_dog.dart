import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/pin_cache.dart';
import 'dog_profile_screen.dart';

/// The owner's "Remove dog" (round 2, 2026-11-16: "I'm not able to find a way
/// to delete a dog's profile easily"). It sits in two places: the full profile
/// screen's app bar and each row of My Dogs. Deliberately not inside the
/// profile body, which the map also shows in a bottom sheet.
///
/// Vortex's ruling: the dog comes off the map, scans, search and My Dogs at
/// once ([DogRepository.archiveDog]); its photos and comments are deleted for
/// good 30 days later by a server job; until then the owner can restore it
/// from "Removed" at the bottom of My Dogs ([DogRepository.restoreDog]).
enum _OwnerAction { remove, restore }

/// The owner's menu on a dog: "Remove dog" while it is active, "Restore dog"
/// while it is removed and still restorable. Everyone else gets nothing (they
/// have [ReportDogMenu] instead).
class OwnerDogMenu extends ConsumerWidget {
  const OwnerDogMenu({super.key, required this.dog, this.leaveOnRemove = false});

  final Dog dog;

  /// True on the dog's own page: once the dog is removed there is nothing to
  /// show, so the page closes.
  final bool leaveOnRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider);
    if (me == null || me.uid != dog.registeredBy) {
      return const SizedBox.shrink();
    }
    if (dog.isArchived && !canRestore(dog)) return const SizedBox.shrink();
    final t = context.snout;
    return PopupMenuButton<_OwnerAction>(
      tooltip: 'Options for ${dog.name}',
      onSelected: (action) async {
        if (action == _OwnerAction.restore) {
          await restoreRemovedDog(context, ref, dog);
          return;
        }
        final removed = await confirmAndRemoveDog(context, ref, dog);
        if (removed && leaveOnRemove && context.mounted) {
          final nav = Navigator.of(context);
          if (nav.canPop()) {
            nav.pop();
          } else {
            GoRouter.maybeOf(context)?.go('/my-dogs');
          }
        }
      },
      itemBuilder: (_) => [
        if (dog.isArchived)
          const PopupMenuItem(
            value: _OwnerAction.restore,
            child: Text('Restore dog'),
          )
        else
          PopupMenuItem(
            value: _OwnerAction.remove,
            child: Text('Remove dog', style: TextStyle(color: t.redPencil)),
          ),
      ],
    );
  }
}

/// Whether a removed dog can still come back: inside its 30 days, or removed
/// before the clock existed. The rules make the same check.
bool canRestore(Dog dog, {DateTime? now}) {
  final purgeAt = dog.purgeAt;
  return purgeAt == null || (now ?? DateTime.now()).isBefore(purgeAt);
}

/// Asks first, then removes. Returns true when the dog was removed. The
/// snackbar offers Undo, which restores at once.
Future<bool> confirmAndRemoveDog(
    BuildContext context, WidgetRef ref, Dog dog) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => RemoveDogDialog(dog: dog),
  );
  if (ok != true || !context.mounted) return false;

  // Read before the await: the page may close (and dispose `ref`) right after.
  final repo = ref.read(dogRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await repo.archiveDog(dog.id);
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t remove ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  ref.invalidate(dogByIdProvider(dog.id));
  // The map's copy of the pin goes too. Held here: Undo can come after this
  // screen has gone.
  final pins = ref.read(pinCacheProvider)..forget(dog.id);
  messenger?.showSnackBar(SnackBar(
    content: Text('${dog.name} was removed.'),
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () =>
          repo.restoreDog(dog.id).then((_) => pins.remember(dog.id), onError: (_) {
        messenger.showSnackBar(SnackBar(
          content: Text('Couldn’t undo. Restore ${dog.name} from My Dogs.'),
        ));
      }),
    ),
  ));
  return true;
}

/// Brings a removed dog back. Its map pin isn't recreated (where it was seen
/// lived only in the pin), and the snackbar says so.
Future<bool> restoreRemovedDog(
    BuildContext context, WidgetRef ref, Dog dog) async {
  final repo = ref.read(dogRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await repo.restoreDog(dog.id);
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t restore ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  ref.invalidate(dogByIdProvider(dog.id));
  ref.read(pinCacheProvider).remember(dog.id);
  messenger?.showSnackBar(SnackBar(
    content: Text('${dog.name} is back. Put them on the map again from their page.'),
  ));
  return true;
}

/// The confirm. Three ledger lines: what happens now, what happens in 30
/// days, and how to change your mind before then.
class RemoveDogDialog extends StatelessWidget {
  const RemoveDogDialog({super.key, required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final name = dog.name;

    Widget line(String label, String text) => Padding(
          padding: const EdgeInsets.only(top: AppSpace.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: Text(label, style: notebookData(t, size: 11)),
              ),
              Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
            ],
          ),
        );

    return AlertDialog(
      title: Text('Remove $name?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            line('RIGHT AWAY', 'Off the map, scans, search and My Dogs.'),
            line('IN 30 DAYS', 'Photos and comments are deleted for good.'),
            line('UNTIL THEN', 'Bring $name back from “Removed” at the bottom of My Dogs.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: t.redPencil),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Remove $name'),
        ),
      ],
    );
  }
}
