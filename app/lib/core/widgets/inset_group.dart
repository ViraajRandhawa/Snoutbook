import 'package:flutter/material.dart';

import 'large_text.dart';
import '../theme/snout_tokens.dart';
import 'heading.dart';
import 'notebook/pencil.dart';

/// An iOS inset grouped section in our colours (spec 3.8): an optional mono
/// header, the rows on raised paper inside a pencil loop with one-pass pencil
/// rules between them (R9-10), an optional footer.
class InsetGroup extends StatelessWidget {
  const InsetGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.padRows = false,
    this.seed,
  });

  final List<Widget> children;
  final String? header;
  final String? footer;

  /// Give rows that have no padding of their own (switch rows) the 16 pt
  /// inset the other rows have.
  final bool padRows;

  /// Seeds the pencil; defaults to the header. Give groups without a header
  /// one, so they don't all wobble alike.
  final Object? seed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final s = seed ?? header ?? 'group';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
              child: Heading(Text(header!.toUpperCase(),
                  style: text.labelSmall?.copyWith(color: t.inkMuted))),
            )
          else
            const SizedBox(height: 22),
          CustomPaint(
            foregroundPainter: PencilPainter(
              seed: 'grp-$s',
              color: t.ink,
              shape: PencilShape.rect,
              radius: 12,
              width: 1.4,
              amp: 1.1,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: t.raised,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < children.length; i++) ...[
                        if (i > 0) PencilSeparator(seed: 'sep-$s-$i'),
                        if (padRows)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: children[i],
                          )
                        else
                          children[i],
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(footer!,
                  style: text.bodySmall?.copyWith(color: t.inkMuted)),
            ),
        ],
      )),
    );
  }
}

/// One row of an [InsetGroup]: a label, an optional detail on the right, and
/// a caret when it opens something. [destructive] rows are tomato.
class InsetRow extends StatelessWidget {
  const InsetRow({
    super.key,
    required this.label,
    this.detail,
    this.onTap,
    this.destructive = false,
    this.caret = true,
    this.leading,
    this.detailBelow = false,
  });

  final String label;
  final String? detail;
  final VoidCallback? onTap;
  final bool destructive;
  final bool caret;
  final Widget? leading;

  /// Puts [detail] under the label, in full, instead of on the right in one
  /// line: for something that must be readable, such as an address. At large
  /// text sizes every detail goes there.
  final bool detailBelow;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final below = detailBelow || largeText(context);
    return Semantics(container: true, button: onTap != null, child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 10)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: text.bodyLarge?.copyWith(
                        color: destructive ? t.tomatoInk : t.ink,
                      ),
                    ),
                    if (detail != null && below)
                      Text(
                        detail!,
                        style: text.bodyMedium?.copyWith(color: t.inkMuted),
                      ),
                  ],
                ),
              ),
              if (detail != null && !below)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      detail!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: text.bodyLarge?.copyWith(color: t.inkMuted),
                    ),
                  ),
                ),
              if (onTap != null && caret && !destructive) ...[
                const SizedBox(width: 6),
                PencilGlyphIcon(
                  PencilGlyph.chevron,
                  size: 16,
                  seed: label,
                  color: t.inkMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    ));
  }
}

/// The rule between two rows: one light pencil pass across the full width
/// (R9-10), 1 pt tall in the layout.
class PencilSeparator extends StatelessWidget {
  const PencilSeparator({required this.seed, super.key});

  final Object seed;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: 1,
          width: double.infinity,
          child: CustomPaint(
            painter: PencilRulePainter(
              seed: seed,
              color: context.snout.rule,
              at: PencilRuleAt.middle,
              width: 1,
              amp: 0.7,
              passes: 1,
            ),
          ),
        ),
      );
}
