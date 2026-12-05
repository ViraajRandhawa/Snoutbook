import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/count_up.dart';
import '../../../core/widgets/dog_photo.dart';
import '../../../core/widgets/entrance.dart';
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
    this.onTap,
  });

  final int rank;
  final String name;
  final int value;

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

/// The top three as round dials in one row (spec 3.7, Vortex's change of
/// 12-05): 1st in the middle, 72 pt and raised, with a 2 pt yellow ring, a
/// glow and a crown; 2nd (56 pt, mint) on the left, 3rd (52 pt, tomato) on the
/// right. They scale in 80 ms apart on the bouncy spring, then the points
/// count up and pop.
class TopDials extends StatelessWidget {
  const TopDials({super.key, required this.entries});

  /// 1 to 3 entries, best first.
  final List<DialEntry> entries;

  /// The order the dials arrive in: the winner first.
  static const _arrival = {1: 0, 2: 1, 3: 2};

  @override
  Widget build(BuildContext context) {
    Widget at(int rank) {
      if (rank > entries.length) return const Expanded(child: SizedBox());
      final delay = Duration(milliseconds: 80 * _arrival[rank]!);
      return Expanded(
        child: Padding(
          // The winner stands higher than the other two.
          padding: EdgeInsets.only(bottom: rank == 1 ? 22 : 0),
          child: Entrance.scale(
            delay: delay,
            child: _Dial(entry: entries[rank - 1], delay: delay),
          ),
        ),
      );
    }

    return Row(
      key: const Key('board-dials'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [at(2), at(1), at(3)],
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
    final size = switch (rank) { 1 => 72.0, 2 => 56.0, _ => 52.0 };
    final color = placeColor(t, rank)!;
    final first = rank == 1;
    final name = Text(
      entry.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: (first ? text.titleMedium : text.bodySmall)?.copyWith(
        fontWeight: FontWeight.w600,
        color: entry.you ? t.onHighlighter : t.ink,
      ),
    );
    return Semantics(
      button: entry.onTap != null,
      label: 'Number $rank, ${entry.name}, ${entry.value} '
          '${entry.unit == 'PTS' ? 'points' : 'scans'}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: entry.onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                _Ring(
                  color: color,
                  width: first ? 2 : 1.25,
                  glow: first,
                  child: _Face(
                    name: entry.name,
                    size: size,
                    dogId: entry.dogId,
                  ),
                ),
                if (first)
                  Positioned(
                    top: -15,
                    child: _Sticker(
                      key: const Key('dial-crown'),
                      color: color,
                      child: Icon(PhosphorIcons.crown(),
                          size: 15, color: t.onHighlighter),
                    ),
                  ),
                Positioned(
                  bottom: -9,
                  child: _Sticker(
                    color: color,
                    child: Text(
                      '$rank',
                      style: text.labelSmall?.copyWith(
                        color: t.onHighlighter,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: entry.you
                  ? DecoratedBox(
                      decoration: BoxDecoration(color: t.highlighter),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: name,
                      ),
                    )
                  : name,
            ),
            const SizedBox(height: 2),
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

/// A small round sticker on a dial: the rank, or the winner's crown.
class _Sticker extends StatelessWidget {
  const _Sticker({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: context.snout.paper, width: 2),
        ),
        child: child,
      );
}

/// The coloured ring round a dial. The winner's glows: three slow pulses,
/// then it rests lit (a steady glow under Reduce Motion).
class _Ring extends StatefulWidget {
  const _Ring({
    required this.color,
    required this.width,
    required this.glow,
    required this.child,
  });

  final Color color;
  final double width;
  final bool glow;
  final Widget child;

  @override
  State<_Ring> createState() => _RingState();
}

class _RingState extends State<_Ring> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || !widget.glow) return;
    _started = true;
    if (AppMotion.reduced(context)) {
      _pulse.value = 0.5;
    } else {
      // Three pulses up and down, ending at rest, so the screen goes still.
      unawaited(_pulse.repeat(reverse: true, count: 6));
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _pulse,
        child: widget.child,
        builder: (context, child) {
          final v = Curves.easeInOut.transform(_pulse.value);
          return Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: widget.color, width: widget.width),
              boxShadow: widget.glow
                  ? [
                      BoxShadow(
                        color: widget.color.withValues(alpha: 0.25 + 0.3 * v),
                        blurRadius: 10 + 10 * v,
                        spreadRadius: 1 + v,
                      ),
                    ]
                  : null,
            ),
            child: child,
          );
        },
      );
}

/// A person's initial on a disc, or a dog's photo when the dial is a dog's.
class _Face extends ConsumerWidget {
  const _Face({required this.name, required this.size, this.dogId});

  final String name;
  final double size;
  final String? dogId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = dogId;
    if (id != null) {
      final dog = ref.watch(dogByIdProvider(id)).value;
      if (dog != null && (dog.photoBase64 ?? '').isNotEmpty) {
        return DogPhoto(dog: dog, size: size, borderRadius: size / 2);
      }
    }
    return InitialDisc(name: name, size: size);
  }
}

/// A round disc with [name]'s first letter; filled with [fill] (one of the
/// highlighters, ink on it) or plain raised paper.
class InitialDisc extends StatelessWidget {
  const InitialDisc({super.key, required this.name, required this.size, this.fill});

  final String name;
  final double size;
  final Color? fill;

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
        border: fill == null ? Border.all(color: t.rule) : null,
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

/// A board row from 4th place down: rank, disc, name with a small line under
/// it, the number on the right. Yours is highlighted. Rows fade and rise in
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
                InitialDisc(name: name, size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyLarge?.copyWith(color: ink),
                      ),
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
      child: Text(
        line,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context)
            .textTheme
            .labelMedium
            ?.copyWith(color: t.onHighlighter, fontWeight: FontWeight.w600),
      ),
    );
  }
}
