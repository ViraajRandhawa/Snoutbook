import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/icons/phosphor_icons.dart';
import '../../../core/format/dog_id.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/dogs/dog.dart';
import '../../dog_profile/presentation/remove_dog.dart';
import '../application/my_dogs_providers.dart';
import 'check_home.dart';

/// MY DOGS (S-09). Dogs **this user registered** — nobody else's.
///
/// Was "Community dogs", a browse-all directory of every registered dog. That
/// was drift from scope-v1's "My Dogs (registered by me)" and the owner read it
/// as a privacy problem; ADR-0018 removed it.
///
/// Worth knowing before "fixing" this screen: narrowing the list did **not**
/// make dog data private. Dogs are public-read by ADR-0012 and still reachable
/// by scan or direct link — that's the product's premise, not an oversight.
class MyDogsScreen extends ConsumerWidget {
  const MyDogsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dogs = ref.watch(myDogsProvider);
    // Removed dogs sit at the bottom for their 30 days (round 2). A failed or
    // slow load just leaves the section out; the active list still shows.
    final removed = ref.watch(removedDogsProvider).value ?? const <Dog>[];

    return Scaffold(
      appBar: AppBar(title: const Text('My dogs')),
      body: dogs.when(
        loading: () => ListView(
          padding: const EdgeInsets.all(AppSpace.l),
          children: const [
            SkeletonBlock(height: 64, radius: 2),
            SizedBox(height: 8),
            SkeletonBlock(height: 64, radius: 2),
            SizedBox(height: 8),
            SkeletonBlock(height: 64, radius: 2),
          ],
        ),
        error: (e, _) => const NotebookMessage(
          error: true,
          title: 'Sorry, we couldn’t load your dogs',
          subtitle: 'Check your connection and try again.',
        ),
        data: (list) {
          if (list.isEmpty && removed.isEmpty) {
            return NotebookMessage(
              title: 'No dogs yet',
              subtitle: 'Dogs you register will show up here.',
              action: FilledButton.icon(
                onPressed: () => context.go('/register'),
                icon: Icon(PhosphorIcons.plus()),
                label: const Text('Register a dog'),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
            children: [
              CheckHomeList(dogs: list),
              for (final dog in list) _DogRow(dog: dog),
              if (removed.isNotEmpty) ...[
                const _RemovedHeader(),
                for (final dog in removed) _RemovedRow(dog: dog),
                const SizedBox(height: AppSpace.xl),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A catalog row: 48 pt photo, name, one muted line, the ID in mono at the
/// right, and a hairline below. No cards.
class _DogRow extends ConsumerWidget {
  const _DogRow({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.snout;
    final theme = Theme.of(context);
    final subtitle = [
      if (dog.ageBand != 'unknown') dog.ageBand,
      if (dog.sex != 'unknown') dog.sex,
      if (dog.areaLabel != null && dog.areaLabel!.isNotEmpty) dog.areaLabel!,
    ].join(' · ');

    // Swipe left to remove, or use the row's menu. Either way the confirm
    // decides; the row then leaves with the dog list, not with the swipe.
    return Dismissible(
      key: ValueKey('dismiss-${dog.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await confirmAndRemoveDog(context, ref, dog);
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpace.m),
        color: t.redPencil,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(PhosphorIcons.trash(), color: t.paper, size: 20),
            const SizedBox(width: 6),
            Text('Remove', style: theme.textTheme.labelLarge?.copyWith(color: t.paper)),
          ],
        ),
      ),
      child: _rowBody(context, t, theme, subtitle),
    );
  }

  Widget _rowBody(BuildContext context, SnoutTokens t, ThemeData theme, String subtitle) {
    return InkWell(
      onTap: () => context.push('/dog/${dog.id}'),
      child: Container(
        height: 64,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: t.rule)),
        ),
        child: Row(
          children: [
            DogPhoto(dog: dog, size: 48, borderRadius: 2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(dog.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: t.inkMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(dogIdShort(dog.id), style: notebookData(t, size: 12)),
            OwnerDogMenu(dog: dog),
          ],
        ),
      ),
    );
  }
}

/// "REMOVED", and what that means, above the owner's removed dogs.
class _RemovedHeader extends StatelessWidget {
  const _RemovedHeader();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl, bottom: AppSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('REMOVED', style: notebookData(t, size: 12)),
          const SizedBox(height: 4),
          Text(
            'Their photos and comments are deleted for good 30 days after you '
            'removed them. Restore one to bring it back.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: t.inkMuted),
          ),
        ],
      ),
    );
  }
}

/// A removed dog: faded photo, name, when it goes for good, and Restore.
class _RemovedRow extends ConsumerWidget {
  const _RemovedRow({required this.dog});

  final Dog dog;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.snout;
    final theme = Theme.of(context);
    final purgeAt = dog.purgeAt;
    final restorable = canRestore(dog);
    final when = purgeAt == null
        ? 'Removed'
        : restorable
            ? 'Deleted for good on ${purgeAt.day} ${_months[purgeAt.month - 1]}'
            : 'Being deleted';

    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.rule)),
      ),
      child: Row(
        children: [
          Opacity(
            opacity: 0.5,
            child: DogPhoto(dog: dog, size: 48, borderRadius: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dog.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(color: t.inkMuted)),
                Text(when,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: t.inkMuted)),
              ],
            ),
          ),
          if (restorable)
            TextButton(
              onPressed: () => restoreRemovedDog(context, ref, dog),
              child: Text('Restore', semanticsLabel: 'Restore ${dog.name}'),
            ),
        ],
      ),
    );
  }
}
