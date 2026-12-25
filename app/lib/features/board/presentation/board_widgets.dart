import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/springs.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/count_up.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/entrance.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/notebook/tape.dart';
import '../../avatar/presentation/user_avatar.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;

/// One of the top three on the board.
class DialEntry {
  const DialEntry({
    required this.rank,
    required this.name,
    required this.value,
    required this.unit,
    this.you = false,
    this.dogId,
    this.uid,
    this.onTap,
    this.handle,
  });

  final int rank;
  final String name;
  final int value;

  /// Their username, without the "@", once loaded (people board only).
  final String? handle;

  /// Set on the people board: the dial shows their profile photo, if any.
  final String? uid;

  /// `PTS` or `SCANS`.
  final String unit;
  final bool you;

  /// Set on the dog board: the dial shows the dog's photo.
  final String? dogId;
  final VoidCallback? onTap;
}

/// The board's ring colour for [rank]: yellow 1st, mint 2nd, tomato 3rd
/// (spec 5, roles); null below the top three.
Color? placeColor(SnoutTokens t, int rank) => switch (rank) {
      1 => t.highlighter,
      2 => t.mint,
      3 => t.tomato,
      _ => null,
    };

/// The top three as hand-drawn dials in one row (R9-3,
/// notes/r9-mockups/you.html): 1st in the middle, 112 pt, its pencil ring in
/// highlighter under a TOP DOG tape; 2nd (mint) on the left and 3rd (tomato)
/// on the right, 84 pt. Each ring is seeded by the name, so it is the same
/// every time; a numbered badge sits on its foot. Names are whole and wrap.
/// The dials scale in 80 ms apart and their rings draw themselves in (at once
/// under Reduce Motion), then the points count up.
class TopDials extends StatelessWidget {
  const TopDials({super.key, required this.entries});

  /// 1 to 3 entries, best first.
  final List<DialEntry> entries;

  /// The order the dials arrive in: the winner first.
  static const _arrival = {1: 0, 2: 1, 3: 2};

  @override
  Widget build(BuildContext context) {
    Widget at(int rank) {
      // The winner's column is a quarter wider (1fr 1.25fr 1fr).
      final flex = rank == 1 ? 5 : 4;
      if (rank > entries.length) {
        return Expanded(flex: flex, child: const SizedBox());
      }
      final delay = Duration(milliseconds: 80 * _arrival[rank]!);
      return Expanded(
        flex: flex,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Entrance.scale(
            delay: delay,
            child: _Dial(entry: entries[rank - 1], delay: delay),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        key: const Key('board-dials'),
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [at(2), at(1), at(3)],
      ),
    );
  }
}

class _Dial extends StatelessWidget {
  const _Dial({required this.entry, required this.delay});

  final DialEntry entry;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final rank = entry.rank;
    final first = rank == 1;
    final size = first ? 112.0 : 84.0;
    final inset = first ? 12.0 : 10.0;
    final color = placeColor(t, rank)!;
    final marked = first || entry.you;
    final reduced = AppMotion.reduced(context);
    final base = first
        ? text.titleMedium?.copyWith(fontSize: 20, height: 25 / 20)
        : text.titleMedium;
    // The whole name, wrapping onto as many lines as it needs (R9-3); the
    // winner's, and yours, marked in highlighter line by line.
    final name = Text(
      entry.name,
      key: ValueKey('dial-name-$rank'),
      textAlign: TextAlign.center,
      style: base?.copyWith(
        fontWeight: FontWeight.w600,
        color: marked ? t.onHighlighter : t.ink,
        background: marked ? (Paint()..color = t.highlighter) : null,
      ),
    );
    return Semantics(
      button: entry.onTap != null,
      label: 'Number $rank${first ? ', Top Dog' : ''}, ${entry.name}, '
          '${entry.handle == null ? '' : 'at ${entry.handle}, '}'
          '${entry.value} ${entry.unit == 'PTS' ? 'points' : 'scans'}',
      onTap: entry.onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: entry.onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (first)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Tape(key: Key('dial-top-dog'), label: 'TOP DOG'),
              ),
            SizedBox.square(
              dimension: size,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.all(inset),
                      child: _Face(
                        name: entry.name,
                        size: size - 2 * inset,
                        dogId: entry.dogId,
                        uid: entry.uid,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 700),
                      curve: Curves.easeOutCubic,
                      builder: (context, progress, _) => CustomPaint(
                        painter: PencilPainter(
                          seed: entry.dogId ?? entry.name,
                          color: color,
                          width: first ? 3.2 : 2.6,
                          progress: progress,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (size - 28) / 2,
                    bottom: -12,
                    child: _Badge(rank: rank, color: color),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: name,
            ),
            if (entry.handle case final h?)
              Text(
                '@$h',
                key: ValueKey('dial-handle-$rank'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(color: t.inkMuted),
              ),
            const SizedBox(height: 4),
            CountUp(
              value: entry.value,
              suffix: ' ${entry.unit}',
              delay: delay + const Duration(milliseconds: 250),
              pop: true,
              style: text.labelMedium?.copyWith(color: t.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The place number on a dial's foot: a disc in the place colour inside a
/// thin pencil ring.
class _Badge extends StatelessWidget {
  const _Badge({required this.rank, required this.color});

  final int rank;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return SizedBox.square(
      dimension: 28,
      child: CustomPaint(
        painter: PencilPainter(
          seed: rank * 97,
          color: t.ink,
          width: 1.3,
          passes: 1,
          fill: color,
          fillInset: 0,
        ),
        child: Center(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: Text(
              '$rank',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontSize: 14,
                    height: 1,
                    color: t.onHighlighter,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A person's initial on a disc, or a dog's photo when the dial is a dog's.
class _Face extends ConsumerWidget {
  const _Face({required this.name, required this.size, this.dogId, this.uid});

  final String name;
  final double size;
  final String? dogId;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = dogId;
    if (id != null) {
      final dog = ref.watch(dogByIdProvider(id)).value;
      if (dog != null && (dog.photoBase64 ?? '').isNotEmpty) {
        return DogPhoto(dog: dog, size: size, borderRadius: size / 2);
      }
    }
    return UserAvatar(
        uid: uid, size: size, fallback: InitialDisc(name: name, size: size));
  }
}

/// A round disc with [name]'s first letter; filled with [fill] (one of the
/// highlighters, ink on it) or plain raised paper.
class InitialDisc extends StatelessWidget {
  const InitialDisc({
    super.key,
    required this.name,
    required this.size,
    this.fill,
    this.border = true,
  });

  final String name;
  final double size;
  final Color? fill;

  /// The thin rule round an unfilled disc; off when a pencil ring is drawn
  /// round it instead.
  final bool border;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final trimmed = name.trim();
    final initial = trimmed.isEmpty
        ? '?'
        : String.fromCharCode(trimmed.runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill ?? t.raised,
        border: fill == null && border ? Border.all(color: t.rule) : null,
      ),
      child: ExcludeSemantics(
        child: Text(
          initial,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontSize: size * 0.44,
                height: 1,
                color: fill == null ? t.ink : t.onHighlighter,
              ),
        ),
      ),
    );
  }
}

/// A board row from 4th place down: rank, disc in a pencil ring, the whole
/// name with a small line under it, the number on the right. Yours is highlighted. Rows fade and rise in
/// 20 ms apart (spec 3.7).
class LedgerRow extends StatelessWidget {
  const LedgerRow({
    super.key,
    required this.rank,
    required this.name,
    required this.value,
    required this.unit,
    this.sub,
    this.you = false,
    this.delay = Duration.zero,
    this.uid,
    this.onTap,
  });

  final int rank;
  final String name;
  final int value;
  final String unit;

  /// `4 MET · 1 ADDED` for people; nothing for dogs.
  final String? sub;
  final bool you;
  final Duration delay;

  /// A person's row: their profile photo, if any, in place of the initial.
  final String? uid;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final ink = you ? t.onHighlighter : t.ink;
    final muted = you ? t.onHighlighter : t.inkMuted;
    return Entrance.rise(
      delay: delay,
      child: Material(
        color: you ? t.highlighter : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: t.rule, width: 0.5)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: Text('$rank',
                      style: text.labelMedium?.copyWith(color: muted)),
                ),
                SizedBox.square(
                  dimension: 40,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: UserAvatar(
                              uid: uid,
                              size: 32,
                              fallback: InitialDisc(name: name, size: 32, border: false)),
                        ),
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: PencilPainter(
                            seed: name,
                            color: ink,
                            width: 1.3,
                            passes: 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The whole name, wrapping (R9-3).
                      Text(name, style: text.bodyLarge?.copyWith(color: ink)),
                      if (sub != null)
                        Text(sub!,
                            style: text.labelSmall?.copyWith(color: muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                CountUp(
                  value: value,
                  suffix: ' $unit',
                  delay: delay,
                  style: text.labelMedium
                      ?.copyWith(color: ink, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Your line pinned under the board when your row isn't among those shown:
/// `YOU · #14 · 12 PTS TO PASS ASHA`.
class YouBar extends StatelessWidget {
  const YouBar({super.key, required this.line});

  final String line;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Container(
      key: const Key('you-bar'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: t.highlighter,
        border: Border(top: BorderSide(color: t.rule, width: 0.5)),
      ),
      // The whole line, however long the name in it (R9-3): the bar grows.
      child: Text(
        line,
        style: Theme.of(context)
            .textTheme
            .labelMedium
            ?.copyWith(color: t.onHighlighter, fontWeight: FontWeight.w600),
      ),
    );
  }
}
