import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/field_name.dart';
import '../../../core/widgets/large_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/message_stays.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/map/map_pin_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../map/data/pin_cache.dart';
import '../../my_dogs/application/my_dogs_providers.dart';
import 'dog_profile_screen.dart';
import '../../../core/widgets/busy.dart';

/// The owner's two ways to take a dog down (ADR-0030, round 3; Vortex: "delete
/// = gone for good, archive = kept in the owner's Archive; in both cases never
/// a scan match and never on the map, for anyone"). They sit in two places:
/// the full profile screen's app bar and each row of My Dogs. Deliberately not
/// inside the profile body, which the map also shows in a bottom sheet.
///
/// - **Archive** ([DogRepository.archiveDog]): hidden at once from everyone
///   else, scans and the map; kept in the Archive at the bottom of My Dogs
///   until the owner restores it ([DogRepository.restoreDog]), at any time.
/// - **Delete** ([DogRepository.deleteDog]): the owner types the
///   dog's name, then the dog, its photos, comments and map pin are erased.
enum _OwnerAction { edit, archive, restore, delete }

/// The owner's menu on a dog: Edit (in My Dogs), Archive (or Restore, once
/// archived) and Delete. Everyone else gets nothing (they have
/// [ReportDogMenu] instead).
class OwnerDogMenu extends ConsumerWidget {
  const OwnerDogMenu({
    super.key,
    required this.dog,
    this.leaveOnRemove = false,
    this.showEdit = false,
  });

  final Dog dog;

  /// True in My Dogs: Edit opens the same sheet as the profile's pencil. The
  /// profile has the pencil already, so its menu leaves Edit out.
  final bool showEdit;

  /// True on the dog's own page: once the dog is archived or deleted there is
  /// nothing to show, so the page closes.
  final bool leaveOnRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider);
    if (me == null || me.uid != dog.registeredBy) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    return PopupMenuButton<_OwnerAction>(
      tooltip: 'Options for ${dog.name}',
      onSelected: (action) async {
        var gone = false;
        switch (action) {
          case _OwnerAction.edit:
            await showEditDogSheet(context, ref, dog);
          case _OwnerAction.restore:
            await restoreArchivedDog(context, dog);
          case _OwnerAction.archive:
            gone = await confirmAndArchiveDog(context, dog);
          case _OwnerAction.delete:
            gone = await confirmAndDeleteDog(context, dog);
        }
        if (gone && leaveOnRemove && context.mounted) {
          final nav = Navigator.of(context);
          if (nav.canPop()) {
            nav.pop();
          } else {
            GoRouter.maybeOf(context)?.go('/my-dogs');
          }
        }
      },
      itemBuilder: (_) => [
        if (showEdit && !dog.isArchived)
          const PopupMenuItem(
            value: _OwnerAction.edit,
            child: Text('Edit'),
          ),
        if (dog.isArchived)
          const PopupMenuItem(
            value: _OwnerAction.restore,
            child: Text('Restore dog'),
          )
        else
          const PopupMenuItem(
            value: _OwnerAction.archive,
            child: Text('Archive'),
          ),
        PopupMenuItem(
          value: _OwnerAction.delete,
          child: Text('Delete', style: TextStyle(color: t.redPencil)),
        ),
      ],
    );
  }
}

/// Asks first, then archives. Returns true when the dog was archived. The
/// snackbar offers Undo, which restores at once.
Future<bool> confirmAndArchiveDog(
    BuildContext context, Dog dog) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => ArchiveDogDialog(dog: dog),
  );
  if (ok != true || !context.mounted) return false;

  // Read before the await: the page may close (and dispose `ref`) while it
  // runs, so everything after it goes through the app's container.
  final app = ProviderScope.containerOf(context, listen: false);
  final repo = app.read(dogRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await whileBusy(context, () => repo.archiveDog(dog.id));
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t archive ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  app.invalidate(dogByIdProvider(dog.id));
  // The map's copy of the pin goes too. Held here: Undo can come after this
  // screen has gone.
  final pins = app.read(pinCacheProvider)..forget(dog.id);
  messenger?.showSnackBar(SnackBar(
    content: Text('${dog.name} was archived.'),
    persist: messageStays(messenger),
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () =>
          repo.restoreDog(dog.id).then((_) {
        pins.remember(dog.id);
        app.invalidate(dogByIdProvider(dog.id));
      }, onError: (_) {
        messenger.showSnackBar(SnackBar(
          content: Text('Couldn’t undo. Restore ${dog.name} from My Dogs.'),
        ));
      }),
    ),
  ));
  return true;
}

/// Brings an archived dog back. Archiving only hides its map pin, so it is on
/// the map again; one archived before pins were kept (11 December 2026) has
/// none left. The snackbar says which.
Future<bool> restoreArchivedDog(
    BuildContext context, Dog dog) async {
  final app = ProviderScope.containerOf(context, listen: false);
  final repo = app.read(dogRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await whileBusy(context, () => repo.restoreDog(dog.id));
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t restore ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  app.invalidate(dogByIdProvider(dog.id));
  app.read(pinCacheProvider).remember(dog.id);
  bool? onMap;
  try {
    final pin = await app
        .read(mapPinRepositoryProvider)
        .watchPin(dog.id)
        .first
        .timeout(const Duration(seconds: 3));
    onMap = pin != null && pin.isShownAt(DateTime.now());
  } catch (_) {
    // Restored all the same: say no more than that.
  }
  messenger?.showSnackBar(SnackBar(
    content: Text(switch (onMap) {
      true => '${dog.name} is back, and on the map again.',
      false => '${dog.name} is back. You can put them on the map from their page.',
      null => '${dog.name} is back.',
    }),
  ));
  return true;
}

/// Asks the owner to type the dog's name, then deletes it for good. Returns
/// true when the dog was deleted. There is no Undo.
Future<bool> confirmAndDeleteDog(
    BuildContext context, Dog dog) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => DeleteDogDialog(dog: dog),
  );
  if (ok != true || !context.mounted) return false;

  final app = ProviderScope.containerOf(context, listen: false);
  final repo = app.read(dogRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await whileBusy(context, () => repo.deleteDog(dog.id));
  } catch (_) {
    messenger?.showSnackBar(SnackBar(
      content: Text('Couldn’t delete ${dog.name}. Check your connection and try again.'),
    ));
    return false;
  }
  // The service deletes the pin too; this takes it off this phone's map now.
  app.read(pinCacheProvider).forget(dog.id);
  app.invalidate(dogByIdProvider(dog.id));
  refreshMyDogs(app);
  messenger?.showSnackBar(SnackBar(content: Text('${dog.name} was deleted.')));
  return true;
}

/// One ledger line in the confirms: a mono label and what it means.
class _LedgerLine extends StatelessWidget {
  const _LedgerLine(this.label, this.text);

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: notebookData(t, size: 11)),
          ),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

/// The archive confirm: what happens now, and how to change your mind.
class ArchiveDogDialog extends StatelessWidget {
  const ArchiveDogDialog({super.key, required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final name = dog.name;
    return AlertDialog(
      scrollable: true,
      title: Heading(Text('Archive $name?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _LedgerLine('RIGHT AWAY',
              'Hidden from everyone else. Off the map and out of scans.'),
          _LedgerLine('KEPT',
              'In your Archive at the bottom of My Dogs. Restore $name any time.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Archive $name'),
        ),
      ],
    );
  }
}

/// The delete confirm. The button stays off until the owner has typed the
/// dog's name (any case; "DELETE" for a dog with no name).
class DeleteDogDialog extends StatefulWidget {
  const DeleteDogDialog({super.key, required this.dog});

  final Dog dog;

  /// What the owner must type.
  static String phraseFor(Dog dog) =>
      dog.name.trim().isEmpty ? 'DELETE' : dog.name.trim();

  @override
  State<DeleteDogDialog> createState() => _DeleteDogDialogState();
}

class _DeleteDogDialogState extends State<DeleteDogDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  bool get _matches =>
      sameTyped(_typed.text, DeleteDogDialog.phraseFor(widget.dog));

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final name = widget.dog.name;
    final phrase = DeleteDogDialog.phraseFor(widget.dog);
    final ask = 'Type $phrase to confirm';
    final large = largeText(context);
    final field = TextField(
      controller: _typed,
      autocorrect: false,
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      textCapitalization: TextCapitalization.none,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: large ? null : ask),
    );
    return AlertDialog(
      scrollable: true,
      title: Heading(Text('Delete $name for good?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _LedgerLine('GONE AT ONCE',
              'The profile, photos, comments and map pin. Scans never offer it again.'),
          const _LedgerLine('NO UNDO',
              'To hide a dog for now, archive it instead.'),
          const SizedBox(height: AppSpace.m),
          // Inside the field the words have one line, so large text stands
          // above it.
          if (large) ...[
            ExcludeSemantics(child: Text(ask)),
            FieldName(ask, child: field),
          ] else
            field,
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: t.redPencil),
          onPressed: _matches ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Delete for good'),
        ),
      ],
    );
  }
}

/// Whether [typed] is [phrase] as a person types it: case, outer spaces,
/// runs of spaces and the phone's curly quotes and dashes don't count (L11:
/// iOS turns "Ollie's" into "Ollie’s").
bool sameTyped(String typed, String phrase) {
  String plain(String v) => v
      .replaceAll(RegExp('[‘’‚‛′`]'), "'")
      .replaceAll(RegExp('[“”„‟″]'), '"')
      .replaceAll(RegExp('[‐‑‒–—―]'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();
  return plain(typed) == plain(phrase);
}
