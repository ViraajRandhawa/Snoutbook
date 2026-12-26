import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/state/told.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/not_loaded.dart';
import '../../../data/confirmations/scan_confirmation.dart';
import '../../../data/dogs/dog.dart';
import '../../auth/application/auth_controller.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
import '../../../core/widgets/busy.dart';

/// Whether the signed-in person has the `admin == true` claim. Re-read when
/// the account changes.
final isAdminProvider = FutureProvider<bool>((ref) {
  if (ref.watch(currentUserProvider) == null) return Future.value(false);
  return ref.watch(confirmationRepositoryProvider).isAdmin();
});

/// Only Snoutbook (the admin) reviews other people's confirmations; owners
/// get no review UI (Vortex's ruling, 2026-11-25).
final canReviewProvider = Provider<bool>((ref) {
  if (ref.watch(currentUserProvider) == null) return false;
  return ref.watch(isAdminProvider).value ?? false;
});

/// Pending "yes" confirmations, newest first. Empty unless admin.
final toReviewProvider = StreamProvider<List<ScanConfirmation>>((ref) {
  if (!ref.watch(canReviewProvider)) return Stream.value(const []);
  return ref.watch(confirmationRepositoryProvider).watchToReview();
});

/// "Sightings to review" on the You page, shown only to the admin.
class SightingsReviewRow extends ConsumerWidget {
  const SightingsReviewRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(canReviewProvider)) return const SizedBox.shrink();
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final n = ref.watch(toReviewProvider).value?.length ?? 0;
    return InkWell(
      onTap: () => context.push('/settings/review'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
        child: Row(
          children: [
            Icon(PhosphorIcons.images(), size: 20, color: t.ink),
            const SizedBox(width: AppSpace.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sightings to review', style: text.bodyLarge),
                  Text(
                    n == 0 ? 'Nothing waiting' : '$n waiting',
                    style: text.bodySmall?.copyWith(color: t.inkMuted),
                  ),
                ],
              ),
            ),
            Icon(PhosphorIcons.caretRight(), size: 16, color: t.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// Someone said `yes, this is <dog>` about a dog that isn't theirs. The
/// admin compares the crop with the dog and approves or rejects it. Who
/// confirmed is never shown (ADR-0036 §6).
class SightingsReviewScreen extends ConsumerWidget {
  const SightingsReviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final items = ref.watch(toReviewProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Sightings to review')),
      body: items.when(
        // Told at once, not after the ten retries, and never an old list or
        // "Nothing to review." in its place (sb47).
        skipLoadingOnReload: true,
        loading: () => const Loading(
            child: Center(child: CircularProgressIndicator())),
        error: (_, _) => Padding(
          padding: const EdgeInsets.all(AppSpace.l),
          child: NotLoaded(
            'Couldn’t load these.',
            retryKey: const Key('review-retry'),
            onRetry: () => readAgain(ref, toReviewProvider,
                () => ref.invalidate(toReviewProvider)),
          ),
        ),
        data: (list) => list.isEmpty
            ? Center(
                child: Text('Nothing to review.',
                    style: text.bodyMedium?.copyWith(color: t.inkMuted)),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(AppSpace.l),
                itemCount: list.length,
                separatorBuilder: (_, _) => Divider(color: t.rule),
                itemBuilder: (context, i) => SightingCard(item: list[i]),
              ),
      ),
    );
  }
}

class SightingCard extends ConsumerStatefulWidget {
  const SightingCard({super.key, required this.item});

  final ScanConfirmation item;

  @override
  ConsumerState<SightingCard> createState() => _SightingCardState();
}

class _SightingCardState extends ConsumerState<SightingCard> {
  bool _busy = false;

  Future<void> _review(bool approve) async {
    final me = ref.read(currentUserProvider);
    if (me == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(confirmationRepositoryProvider).review(
            item: widget.item,
            uid: me.uid,
            approve: approve,
          );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save that.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    // Kept alive here: a bare read in _review would find auth still loading.
    ref.watch(currentUserProvider);
    final item = widget.item;
    final Dog? dog = ref.watch(dogByIdProvider(item.dogId)).value;
    final score = item.score == null ? null : (item.score! * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            dog == null ? 'A dog' : 'Is this ${dog.name}?',
            style: text.titleMedium,
          ),
          const SizedBox(height: AppSpace.xs),
          Row(
            children: [
              Expanded(child: _Labelled('SIGHTING', _crop(item, t))),
              const SizedBox(width: AppSpace.s),
              Expanded(
                child: _Labelled(
                  'ON FILE',
                  dog == null
                      ? AspectRatio(
                          aspectRatio: 1,
                          child: ColoredBox(color: t.raised),
                        )
                      : AspectRatio(
                          aspectRatio: 1,
                          child: DogPhoto(dog: dog),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            [
              if (score != null) 'Match $score%',
              BreedAgreement.of(item.breedAgreement).label,
              if (item.trainingOk) 'May teach Snoutbook',
            ].join(' · '),
            style: text.bodySmall?.copyWith(color: t.inkMuted),
          ),
          const SizedBox(height: AppSpace.s),
          Row(
            children: [
              Expanded(
                child: AsyncButton.filled(
                  onPressed: _busy ? null : () => _review(true),
                  child: const Text('Approve'),
                ),
              ),
              const SizedBox(width: AppSpace.s),
              Expanded(
                child: AsyncButton.outlined(
                  onPressed: _busy ? null : () => _review(false),
                  child: const Text('Reject'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Widget _crop(ScanConfirmation item, SnoutTokens t) => AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: item.crop == null
            ? ColoredBox(color: t.raised)
            // Half a phone wide at most: decoded small (spec G13).
            : Image.memory(item.crop!,
                cacheWidth: 600, fit: BoxFit.cover, gaplessPlayback: true),
      ),
    );

class _Labelled extends StatelessWidget {
  const _Labelled(this.label, this.child);

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: text.labelSmall?.copyWith(color: context.snout.inkMuted)),
        const SizedBox(height: 4),
        child,
      ],
    );
  }
}

/// Approved pictures of [dog] that its owner confirmed, with Remove
/// (ADR-0037; Privacy Policy 7.12). Others' approved pictures aren't readable
/// by the owner. Hidden when empty. autoDispose: the channel closes with the
/// page (M20).
final learnedPhotosProvider =
    StreamProvider.autoDispose.family<List<ScanConfirmation>, String>((ref, dogId) {
  final me = ref.watch(currentUserProvider);
  if (me == null) return Stream.value(const []);
  return ref
      .watch(confirmationRepositoryProvider)
      .watchLearned(dogId: dogId, uid: me.uid);
});

class LearnedPhotosSection extends ConsumerWidget {
  const LearnedPhotosSection({super.key, required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(learnedPhotosProvider(dog.id)).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.l),
      child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Heading(Text('LEARNED PHOTOS',
              style: text.labelSmall?.copyWith(color: t.inkMuted))),
          const SizedBox(height: 6),
          Text(
            'Photos from your scans that Snoutbook keeps for ${dog.name}.',
            style: text.bodySmall?.copyWith(color: t.inkMuted),
          ),
          const SizedBox(height: AppSpace.s),
          Wrap(
            spacing: AppSpace.s,
            runSpacing: AppSpace.s,
            children: [
              for (final (i, item) in list.indexed)
                SizedBox(
                  width: 96,
                  child: Column(
                    children: [
                      Semantics(
                        image: true,
                        label: 'Learned photo ${i + 1} of ${list.length}',
                        excludeSemantics: true,
                        child: _crop(item, t),
                      ),
                      TextButton(
                        onPressed: () => _remove(context, ref, item),
                        child: Text('Remove',
                            semanticsLabel: 'Remove learned photo ${i + 1}'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      )),
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    ScanConfirmation item,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Remove this photo?'),
        content: const Text('Snoutbook stops using it and deletes it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // Taken now: the page may close while the delete runs.
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await ref.read(confirmationRepositoryProvider).remove(item.id);
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t remove that.')),
        );
      }
      return;
    }
    // Realtime sends no DELETE through the dog-filtered channel: read the
    // list again, or the removed photo stays on the page.
    container.invalidate(learnedPhotosProvider(dog.id));
  }
}
