import 'package:flutter/material.dart';

import '../../../core/theme/snout_tokens.dart';

/// The small horizontal menu at the bottom of every main screen
/// (Scan · My dogs · Add dog · You). Compact on purpose: icon and a short
/// label, [SnoutTokens.menuHeight] tall.
class ShellMenu extends StatelessWidget {
  const ShellMenu({
    required this.currentIndex,
    required this.onSelect,
    super.key,
  });

  final int currentIndex;
  final ValueChanged<int> onSelect;

  static const _items = <({IconData icon, String label})>[
    (icon: Icons.center_focus_strong_rounded, label: 'Scan'),
    (icon: Icons.pets_rounded, label: 'My dogs'),
    (icon: Icons.add_circle_outline_rounded, label: 'Add dog'),
    (icon: Icons.person_outline_rounded, label: 'You'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.snout;
    return ColoredBox(
      color: tokens.menuBackground,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: tokens.menuHeight,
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
    final tokens = context.snout;
    final color = selected ? tokens.menuActive : tokens.menuIdle;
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
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
