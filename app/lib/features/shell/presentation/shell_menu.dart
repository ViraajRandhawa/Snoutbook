import 'package:flutter/material.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/highlighter.dart';

/// The bottom menu under every main screen (Scan · Map · My dogs · Add dog · You):
/// full width, raised, a 1.5 pt ink rule on top, a mono uppercase label under
/// the icon. The active tab's label gets the highlighter swipe.
class ShellMenu extends StatelessWidget {
  const ShellMenu({
    required this.currentIndex,
    required this.onSelect,
    super.key,
  });

  final int currentIndex;
  final ValueChanged<int> onSelect;

  static final _items = <({IconData icon, String label})>[
    (icon: PhosphorIcons.scan(), label: 'Scan'),
    (icon: PhosphorIcons.mapTrifold(), label: 'Map'),
    (icon: PhosphorIcons.dog(), label: 'My dogs'),
    (icon: PhosphorIcons.plusCircle(), label: 'Add dog'),
    (icon: PhosphorIcons.user(), label: 'You'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.raised,
        border: Border(top: BorderSide(color: t.ink, width: 1.5)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: t.menuHeight,
          child: Row(
            children: [
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: _MenuItem(
                    icon: _items[i].icon,
                    label: _items[i].label,
                    selected: i == currentIndex,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final color = selected ? t.ink : t.inkMuted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 2),
            // Five labels share the width: at large text sizes the label
            // shrinks to fit rather than wrapping or clipping.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: HighlighterSwipe(
                active: selected,
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: color),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
