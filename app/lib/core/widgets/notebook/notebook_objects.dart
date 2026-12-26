import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/snout_tokens.dart';
import '../../format/dog_id.dart';
import '../inset_group.dart' show PencilSeparator;
import 'pencil.dart';

/// The entry line above a dog's name: mono, uppercase, dot-separated, e.g.
/// `ENTRY · SB-7K2-Q9M · SINCE JUN 2025`. Only the parts it is given; no new data.
class EntryLine extends StatelessWidget {
  const EntryLine({required this.parts, super.key});

  final List<String> parts;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Text(
      parts.join(' · ').toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: t.inkMuted),
    );
  }
}

/// A dog's ID, wherever it sits next to a name: mono on a highlighter tag.
class IdTag extends StatelessWidget {
  const IdTag(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    // A highlighter stroke, not a box (R9-10): the band wobbles per dog.
    return PencilBand(
      seed: 'id-$id',
      color: t.highlighter,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          dogIdShort(id),
          style: GoogleFonts.ibmPlexMono(
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: t.onHighlighter,
          ),
        ),
      ),
    );
  }
}

/// The taped photo: a profile hero, inset 20 pt, a 6 pt white mount, turned
/// −1.5°, with a highlighter tape strip across the top edge. The only shadow
/// in the app. Lists and thumbnails stay plain 2 pt squares.
class TapedPhoto extends StatelessWidget {
  const TapedPhoto({
    required this.photo,
    this.padding = const EdgeInsets.all(20),
    super.key,
  });

  final Widget photo;

  /// Room around the tilted mount and its tape; less in a grid tile.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: padding,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Transform.rotate(
            angle: -1.5 * math.pi / 180,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.mount,
                boxShadow: [
                  BoxShadow(
                    color: t.ink.withValues(alpha: 0.25),
                    offset: const Offset(0, 2),
                    blurRadius: 6,
                  ),
                ],
              ),
              child: Padding(padding: const EdgeInsets.all(6), child: photo),
            ),
          ),
          Positioned(
            top: -8,
            child: Transform.rotate(
              angle: 3 * math.pi / 180,
              child: Container(width: 56, height: 16, color: t.tape),
            ),
          ),
        ],
      ),
    );
  }
}

/// Facts as a ledger: a mono label column (84 pt) beside the value, a 1 pt ink
/// rule on top and hairlines between rows. Replaces every card of facts.
class Ledger extends StatelessWidget {
  const Ledger({required this.rows, this.seed, super.key});

  /// Each row is (label, value). The label is upper-cased here.
  final List<(String, Widget)> rows;

  /// With a seed (R9-10) the ledger is a pencil group: a loop round the rows
  /// and one-pass pencil rules between them, no top ink rule. Without one it
  /// is the plain ruled ledger.
  final Object? seed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final labelStyle =
        Theme.of(context).textTheme.labelSmall?.copyWith(color: t.inkMuted);
    Widget row((String, Widget) r) => MergeSemantics(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 84,
                child: Text(r.$1.toUpperCase(),
                    semanticsLabel: r.$1, style: labelStyle),
              ),
              Expanded(child: r.$2),
            ],
          ),
        ));
    final s = seed;
    if (s != null) {
      return CustomPaint(
        foregroundPainter: PencilPainter(
          seed: 'ledger-$s',
          color: t.ink,
          shape: PencilShape.rect,
          radius: 12,
          width: 1.4,
          amp: 1.1,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) PencilSeparator(seed: 'ledger-$s-$i'),
                row(rows[i]),
              ],
            ],
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ink, width: 1)),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: i == rows.length - 1 ? Colors.transparent : t.rule,
                    width: 1,
                  ),
                ),
              ),
              child: row(rows[i]),
            ),
        ],
      ),
    );
  }
}

/// A dated journal line for a comment: a mono stamp line (`14 NOV · 09:12 ·
/// RIYA · @riya_k`), then the body, with a hairline below.
class JournalLine extends StatelessWidget {
  const JournalLine(
      {required this.stamp, required this.child, this.handle, super.key});

  final String stamp;
  final Widget child;

  /// The author's username, after the stamp and never upper-cased: a
  /// username is lowercase, and `@RIYA_K` is not one (sb39).
  final String? handle;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.rule, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              stamp.toUpperCase() + (handle == null ? '' : ' · @$handle'),
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: t.inkMuted),
            ),
            const SizedBox(height: 4),
            child,
          ],
        ),
      ),
    );
  }
}
