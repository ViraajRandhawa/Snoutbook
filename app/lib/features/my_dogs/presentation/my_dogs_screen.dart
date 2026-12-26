import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/notebook_type.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/busy.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/not_loaded.dart';
import '../../../core/widgets/large_title_scaffold.dart';
import '../../../core/widgets/notebook/highlighter.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/dogs/dog.dart';
import '../../dog_profile/presentation/remove_dog.dart';
import '../../shell/application/tab_reset.dart';
import '../../shell/presentation/main_shell.dart';
import '../application/my_dogs_providers.dart';
import 'check_home.dart';
import '../../auth/presentation/account_sheet.dart';
import '../../auth/application/signed_out.dart';
import '../../auth/application/auth_controller.dart';

/// MY DOGS (S-09). Dogs **this user registered** — nobody else's.
///
/// Was "Community dogs", a browse-all directory of every registered dog. That
/// was drift from scope-v1's "My Dogs (registered by me)" and the owner read it
/// as a privacy problem; ADR-0018 removed it.
///
/// Worth knowing before "fixing" this screen: narrowing the list did **not**
/// make dog data private. Dogs are public-read by ADR-0012 and still reachable
/// by scan or direct link — that's the product's premise, not an oversight.
class MyDogsScreen extends ConsumerStatefulWidget {
  const MyDogsScreen({super.key});

  @override
  ConsumerState<MyDogsScreen> createState() => _MyDogsScreenState();
}

class _MyDogsScreenState extends ConsumerState<MyDogsScreen> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Tapping My dogs while it shows goes back to the top of the list.
    ref.onTabReset(ShellTab.myDogs, () {
      if (_scroll.hasClients) {
        _scroll.animateTo(0,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
    if (ref.watch(signedOutBrowsingProvider) &&
        ref.watch(currentUserProvider) == null) {
      return LargeTitleScaffold(
        title: 'My dogs',
        controller: _scroll,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: NotebookMessage(
              paw: true,
              title: 'Your dogs live here',
              subtitle: 'Register the dogs you look after.',
              action: FilledButton(
                key: const Key('my-dogs-sign-up'),
                onPressed: () => requireAccount(context, 'keep your dogs',
                    signInTo: 'see your dogs'),
                child: const Text('Create an account'),
              ),
            ),
          ),
        ],
      );
    }
    final dogs = ref.watch(myDogsProvider);
    final outdated = ref.watch(myDogsOutdatedProvider);
    // Archived dogs sit at the bottom until restored or deleted (ADR-0030). A
    // failed or slow load just leaves the section out; the list still shows.
    final removed = ref.watch(removedDogsProvider).value ?? const <Dog>[];

    // A message fills the page under the large title and stays centred.
    Widget message(Widget child) =>
        SliverFillRemaining(hasScrollBody: false, child: child);

    // The large title (spec G6), collapsing into the bar as the list scrolls.
    return LargeTitleScaffold(
      title: 'My dogs',
      controller: _scroll,
      slivers: dogs.when(
        loading: () => [
          const SliverPadding(
            padding: EdgeInsets.all(AppSpace.l),
            sliver: SliverToBoxAdapter(
              child: Loading(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SkeletonBlock(height: 64, radius: 2),
                SizedBox(height: 8),
                SkeletonBlock(height: 64, radius: 2),
                SizedBox(height: 8),
                SkeletonBlock(height: 64, radius: 2),
              ])),
            ),
          ),
        ],
        error: (e, _) => [
          message(NotebookMessage(
            error: true,
            title: 'Sorry, we couldn’t load your dogs',
            subtitle: 'Check your connection and try again.',
            action: AsyncButton.text(
              buttonKey: const Key('my-dogs-retry'),
              onPressed: () => readMyDogsAgain(ref),
              child: const Text('Try again'),
            ),
          )),
        ],
        data: (list) {
          if (list.isEmpty && removed.isEmpty) {
            return [
              message(NotebookMessage(
                paw: true,
                title: 'No dogs yet',
                subtitle: 'Dogs you register will show up here.',
                action: FilledButton.icon(
                  onPressed: () => openAddDog(context),
                  icon: Icon(PhosphorIcons.plus()),
                  label: const Text('Register a dog'),
                ),
              )),
            ];
          }
          return [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.m, AppSpace.s, AppSpace.m, AppSpace.xl),
              sliver: SliverList.list(children: [
                if (outdated)
                  NotLoaded(
                    'We couldn’t load the newest dogs.',
                    retryKey: const Key('my-dogs-retry'),
                    onRetry: () => readMyDogsAgain(ref),
                  ),
                _Tally(dogs: list.length, archived: removed.length),
                CheckHomeList(dogs: list),
                for (var i = 0; i < list.length; i++)
                  _DogRow(dog: list[i], index: i),
                if (removed.isNotEmpty) ...[
                  const _RemovedHeader(),
                  for (final dog in removed) _RemovedRow(dog: dog),
                  const SizedBox(height: AppSpace.xl),
                ],
              ]),
            ),
          ];
        },
      ),
    );
  }
}

/// The count at the top of the page, as a notebook would keep it:
/// `3 DOGS · 1 ARCHIVED`, the number marked with the highlighter.
class _Tally extends StatelessWidget {
  const _Tally({required this.dogs, required this.archived});

  final int dogs;
  final int archived;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final label = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          HighlighterMark(
            child: Text('$dogs', style: notebookData(t, size: 14)),
          ),
          Text(dogs == 1 ? 'DOG ON YOUR BOOK' : 'DOGS ON YOUR BOOK',
              style: label?.copyWith(color: t.inkMuted)),
          if (archived > 0)
            Text('· $archived ARCHIVED',
                style: label?.copyWith(color: t.inkMuted)),
        ],
      ),
    );
  }
}

/// One dog on the owner's page: its photo taped in at a slight tilt
/// (alternating, like snapshots stuck in by hand), the name in the serif, the
/// ID tag, and where it lives. A hairline below; no cards.
class _DogRow extends StatelessWidget {
  const _DogRow({required this.dog, required this.index});

  final Dog dog;

  /// Its place in the list; sets which way the photo leans.
  final int index;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final facts = [
      if (dog.ageBand != 'unknown') dog.ageBand,
      if (dog.sex != 'unknown') dog.sex,
    ].join(' · ').toUpperCase();
    final area = dog.areaLabel?.trim() ?? '';
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 13;

    // Swipe left to archive, or use the row's menu (Edit, Archive, Delete).
    // Either way the confirm decides; the row then leaves with the dog list,
    // not with the swipe.
    return Dismissible(
      key: ValueKey('dismiss-${dog.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await confirmAndArchiveDog(context, dog);
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpace.m),
        color: t.redPencil,
        child: Text('Archive',
            style: theme.textTheme.labelLarge?.copyWith(color: t.paper)),
      ),
      // A card with its own pencil edge, seeded by the dog's id (R9-10).
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: CustomPaint(
          foregroundPainter: PencilPainter(
            seed: 'card-${dog.id}',
            color: t.ink,
            shape: PencilShape.rect,
            radius: 12,
            width: 1.5,
            amp: 1,
          ),
          child: Material(
            color: t.raised,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Semantics(button: true, child: InkWell(
              onTap: () => context.push('/dog/${dog.id}'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    _MountedPhoto(dog: dog, leanLeft: index.isEven),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The whole name, wrapped if long: never cut off.
                          Text(dog.name,
                              style: theme.textTheme.headlineSmall
                                  ?.copyWith(fontSize: 24)),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              IdTag(dog.id),
                              if (facts.isNotEmpty)
                                Text(facts,
                                    style: theme.textTheme.labelSmall
                                        ?.copyWith(color: t.inkMuted)),
                            ],
                          ),
                          if (area.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(PhosphorIcons.mapPin(),
                                    size: 14, color: t.inkMuted),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(area,
                                      // Large text left "Thir…" of it.
                                      maxLines: largeText ? null : 1,
                                      overflow: largeText
                                          ? null
                                          : TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: t.inkMuted)),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    OwnerDogMenu(dog: dog, showEdit: true),
                  ],
                ),
              ),
            )),
          ),
        ),
      ),
    );
  }
}

/// A small snapshot stuck into the page: a white mount, a strip of tape, a
/// lean of about one degree. No shadow (the profile's hero keeps the only
/// one, DESIGN-notebook.md).
class _MountedPhoto extends StatelessWidget {
  const _MountedPhoto({required this.dog, required this.leanLeft});

  final Dog dog;
  final bool leanLeft;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final lean = (leanLeft ? -1.2 : 1.0) * math.pi / 180;
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Transform.rotate(
            angle: lean,
            // The mount's edge is one light pencil pass (R9-10).
            child: CustomPaint(
              foregroundPainter: PencilPainter(
                seed: 'frame-${dog.id}',
                color: t.inkMuted,
                shape: PencilShape.rect,
                radius: 2,
                width: 1.2,
                passes: 1,
                amp: 0.6,
              ),
              child: Container(
                padding: const EdgeInsets.all(4),
                color: t.mount,
                child: DogPhoto(dog: dog, size: 64, borderRadius: 0),
              ),
            ),
          ),
          Positioned(
            top: -6,
            child: Transform.rotate(
              angle: -lean * 2,
              child: Container(width: 30, height: 10, color: t.tape),
            ),
          ),
        ],
      ),
    );
  }
}

/// "ARCHIVE", and what that means, above the owner's archived dogs.
class _RemovedHeader extends StatelessWidget {
  const _RemovedHeader();

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl, bottom: AppSpace.xs),
      child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Heading(Text('ARCHIVE', style: notebookData(t, size: 12))),
          const SizedBox(height: 4),
          Text(
            'Only you can see these.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: t.inkMuted),
          ),
        ],
      )),
    );
  }
}

/// An archived dog: faded photo, name, when it was archived, Restore, and the
/// owner's menu (Delete).
class _RemovedRow extends StatelessWidget {
  const _RemovedRow({required this.dog});

  final Dog dog;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final at = dog.archivedAt;
    final when =
        at == null ? 'Archived' : 'Archived ${at.day} ${_months[at.month - 1]}';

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
                    style: theme.textTheme.titleMedium
                        ?.copyWith(color: t.inkMuted)),
                Text(when,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: t.inkMuted)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => restoreArchivedDog(context, dog),
            child: Text('Restore', semanticsLabel: 'Restore ${dog.name}'),
          ),
          OwnerDogMenu(dog: dog),
        ],
      ),
    );
  }
}
