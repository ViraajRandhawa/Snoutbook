import 'package:flutter/material.dart';

import '../icons/phosphor_icons.dart';
import '../theme/snout_tokens.dart';

/// An iOS inset grouped section in our colours (spec 3.8): an optional mono
/// header, the rows on raised paper with hairlines between them, an optional
/// footer.
class InsetGroup extends StatelessWidget {
  const InsetGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.padRows = false,
  });

  final List<Widget> children;
  final String? header;
  final String? footer;

  /// Give rows that have no padding of their own (switch rows) the 16 pt
  /// inset the other rows have.
  final bool padRows;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
              child: Text(header!.toUpperCase(),
                  style: text.labelSmall?.copyWith(color: t.inkMuted)),
            )
          else
            const SizedBox(height: 22),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.raised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: t.rule, width: 0.5),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: Divider(height: 0.5, thickness: 0.5, color: t.rule),
                        ),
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
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(footer!,
                  style: text.bodySmall?.copyWith(color: t.inkMuted)),
            ),
        ],
      ),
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
  });

  final String label;
  final String? detail;
  final VoidCallback? onTap;
  final bool destructive;
  final bool caret;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 10)],
              Expanded(
                child: Text(
                  label,
                  style: text.bodyLarge?.copyWith(
                    color: destructive ? t.tomatoInk : t.ink,
                  ),
                ),
              ),
              if (detail != null)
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
                Icon(PhosphorIcons.caretRight(), size: 16, color: t.inkMuted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
