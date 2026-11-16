import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../auth/application/auth_controller.dart';
import 'dog_profile_screen.dart';

/// The owner's way to take a dog down (round 2, 2026-11-16: "I'm not able to
/// find a way to delete a dog's profile easily"). It sits in two places: the
/// full profile screen's app bar and each row of My Dogs. Deliberately not
/// inside the profile body, which the map also shows in a bottom sheet.
///
/// V1 has no hard delete of an identity, so this archives
/// ([DogRepository.archiveDog]). The confirm says exactly what happens to the
/// photos, the comments and the map pin, and never claims more than that.
enum _OwnerAction { delete }

/// A "More" menu with "Delete this dog", shown only to the dog's registrant
/// and only while the dog is active. Everyone else gets nothing (they have
/// [ReportDogMenu] instead).
class OwnerDogMenu extends ConsumerWidget {
  const OwnerDogMenu({super.key, required this.dog, this.leaveOnDelete = false});

  final Dog dog;

  /// True on the dog's own page: once the dog is gone there is nothing to show,
  /// so the page closes.
  final bool leaveOnDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider);
    if (me == null || me.uid != dog.registeredBy || dog.isArchived) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    return PopupMenuButton<_OwnerAction>(
      tooltip: 'Options for ${dog.name}',
      onSelected: (_) async {
        final deleted = await confirmAndDeleteDog(context, ref, dog);
        if (deleted && leaveOnDelete && context.mounted) {
          final nav = Navigator.of(context);
          if (nav.canPop()) {
            nav.pop();
          } else {
            GoRouter.maybeOf(context)?.go('/my-dogs');
          }
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _OwnerAction.delete,
          child: Text('Delete this dog', style: TextStyle(color: t.redPencil)),
        ),
      ],
    );
  }
}

/// Asks first, then archives. Returns true when the dog was taken down.
Future<bool> confirmAndDeleteDog(
    BuildContext context, WidgetRef ref, Dog dog) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => DeleteDogDialog(dog: dog),
  );
  if (ok != true || !context.mounted) return false;

  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await ref.read(dogRepositoryProvider).archiveDog(dog.id);
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t delete ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  ref.invalidate(dogByIdProvider(dog.id));
  messenger?.showSnackBar(SnackBar(content: Text('${dog.name} was deleted.')));
  return true;
}

/// The confirm. One line for each thing the owner might worry about, saying
/// what really happens to it.
class DeleteDogDialog extends StatelessWidget {
  const DeleteDogDialog({super.key, required this.dog});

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
                width: 84,
                child: Text(label, style: notebookData(t, size: 11)),
              ),
              Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
            ],
          ),
        );

    return AlertDialog(
      title: Text('Delete $name?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$name comes off Snoutbook for everyone:',
                style: theme.textTheme.bodyMedium),
            line('MAP PIN', 'Taken down now.'),
            line('SCANS', 'A scan won’t turn up $name any more.'),
            line('MY DOGS', 'Removed from your list.'),
            line('PHOTOS', 'Kept, not erased. Hidden with the page.'),
            line('COMMENTS', 'Kept, not erased. No one can add new ones.'),
            const SizedBox(height: AppSpace.m),
            Text(
              'The page stays reachable only from an old direct link, marked '
              'archived. You can’t undo this from the app.',
              style: theme.textTheme.bodySmall?.copyWith(color: t.inkMuted),
            ),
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
          child: Text('Delete $name'),
        ),
      ],
    );
  }
}
