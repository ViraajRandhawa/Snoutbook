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
import '../../dog_profile/presentation/delete_dog.dart';
import '../application/my_dogs_providers.dart';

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
          if (list.isEmpty) {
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
          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
            itemCount: list.length,
            itemBuilder: (context, i) => _DogRow(dog: list[i]),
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

    // Swipe left to delete, or use the row's menu. Either way the confirm
    // decides; the row then leaves with the dog list, not with the swipe.
    return Dismissible(
      key: ValueKey('dismiss-${dog.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await confirmAndDeleteDog(context, ref, dog);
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
            Text('Delete', style: theme.textTheme.labelLarge?.copyWith(color: t.paper)),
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
