import 'package:flutter/material.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/highlighter.dart';
import '../../../core/widgets/notebook/pencil.dart';
import 'main_shell.dart' show ShellTab;

/// The bottom menu under every main screen, left to right: Near you · My dogs ·
/// SCAN · Add dog · You (owner, 2026-11-16; Map and My dogs swapped
/// 2026-11-21). Scan sits in the centre in a slightly bigger pencil ring
/// raised a little above the bar. Full width, a pencil line on top (seeded
/// `tabbar`: the same line on every screen, R9-10), a mono uppercase label
/// under each icon; the active tab's label gets a pencil highlighter band.
///
/// [currentIndex] and [onSelect] speak in the router's branch indexes
/// ([ShellTab]), not in screen positions: the order on screen is this menu's
/// own business, so deep links and the start tab (Scan) are unaffected.
class ShellMenu extends StatelessWidget {
  const ShellMenu({
    required this.currentIndex,
    required this.onSelect,
    this.badges = const {},
    super.key,
  });

  final int currentIndex;
  final ValueChanged<int> onSelect;

  /// Branches that carry a dot (You, when the Privacy Policy changed: G4).
  final Set<int> badges;

  /// How far the Scan circle rises above the bar's top rule.
  static const scanRaise = 14.0;
  static const scanDiameter = 52.0;

  /// The labels grow with the phone's text only this far, so five fit side by
  /// side. Above it, holding one shows it large ([_HoldForLarge]).
  static const maxLabelScale = 1.2;

  static final _items = <({int branch, IconData icon, String label})>[
    (branch: ShellTab.map, icon: PhosphorIcons.mapTrifold(), label: 'Near you'),
    (branch: ShellTab.myDogs, icon: PhosphorIcons.dog(), label: 'My dogs'),
    (branch: ShellTab.scan, icon: PhosphorIcons.scan(), label: 'Scan'),
    (branch: ShellTab.addDog, icon: PhosphorIcons.plusCircle(), label: 'Add dog'),
    (branch: ShellTab.you, icon: PhosphorIcons.user(), label: 'You'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    // No fill: the menu sits on the page's grid paper (R9-1).
    return CustomPaint(
      foregroundPainter: MenuRulePainter(color: t.ink),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: t.menuHeight,
          child: Row(
            children: [
              for (final item in _items)
                Expanded(
                  child: item.branch == ShellTab.scan
                      ? _ScanItem(
                          icon: item.icon,
                          label: item.label,
                          selected: item.branch == currentIndex,
                          onTap: () => onSelect(item.branch),
                        )
                      : _MenuItem(
                          icon: item.icon,
                          label: item.label,
                          badge: badges.contains(item.branch),
                          selected: item.branch == currentIndex,
                          onTap: () => onSelect(item.branch),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pencil line along the menu's top, cut out round the Scan circle so it
/// stops at the button instead of running through it.
class MenuRulePainter extends CustomPainter {
  const MenuRulePainter({required this.color});

  final Color color;

  /// Paper left between the circle and each end of the line.
  static const gap = 2.0;

  /// Where the line may be drawn in a menu of [size]: everywhere but round the
  /// Scan circle, which sits centred, [ShellMenu.scanRaise] above the top.
  static Path keep(Size size) {
    const r = ShellMenu.scanDiameter / 2;
    return Path.combine(
      PathOperation.difference,
      Path()..addRect(Rect.fromLTRB(0, -8, size.width, 8)),
      Path()
        ..addOval(Rect.fromCircle(
          center: Offset(size.width / 2, r - ShellMenu.scanRaise),
          radius: r + gap,
        )),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipPath(keep(size));
    PencilRulePainter(
      seed: 'tabbar',
      color: color,
      at: PencilRuleAt.top,
      width: 1.8,
      amp: 0.8,
    ).paint(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(MenuRulePainter old) => old.color != color;
}

/// Scan, the app's main action: a bigger icon in an ink-ruled circle that
/// rises [ShellMenu.scanRaise] above the bar, the label under it. The whole
/// slot below the bar's rule is the tap target (at least 48 pt each way); the
/// part of the circle above the rule is drawing only, since a menu cannot take
/// taps outside its own box.
class _ScanItem extends StatelessWidget {
  const _ScanItem({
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
    const d = ShellMenu.scanDiameter;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: _HoldForLarge(icon: icon, label: label, onTap: onTap, child: InkWell(
        key: const Key('menu-scan'),
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Positioned(
              top: -ShellMenu.scanRaise,
              child: Container(
                width: d,
                height: d,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? t.highlighter : t.raised,
                ),
                child: CustomPaint(
                  foregroundPainter: PencilPainter(
                    seed: 'scan-button',
                    color: t.ink,
                    width: 2.2,
                  ),
                  child: Icon(
                    icon,
                    size: 28,
                    color: selected ? t.onHighlighter : t.ink,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 2,
              height: 16,
              child: _Label(label, selected: selected),
            ),
          ],
        ),
      )),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final color = selected ? t.ink : t.inkMuted;
    return Semantics(
      button: true,
      selected: selected,
      label: badge ? '$label, new' : label,
      onTap: onTap,
      excludeSemantics: true,
      child: _HoldForLarge(icon: icon, label: label, onTap: onTap, child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color, size: 22),
                if (badge)
                  Positioned(
                    key: Key('menu-badge-$label'),
                    top: -1,
                    right: -4,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: t.tomato,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.raised, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            _Label(label, selected: selected),
          ],
        ),
      )),
    );
  }
}

/// The words under an icon. Five share the width: one that is still too wide
/// shrinks to fit rather than wrapping or clipping.
class _Label extends StatelessWidget {
  const _Label(this.label, {required this.selected});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: ShellMenu.maxLabelScale,
          child: HighlighterSwipe(
            active: selected,
            seed: 'tab-$label',
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: selected ? t.ink : t.inkMuted),
            ),
          ),
        ),
      ),
    );
  }
}

/// With text larger than the labels grow, holding a tab shows it large in the
/// middle of the screen and letting go opens it, as in Apple's own tab bar.
/// Sliding off it first opens nothing.
class _HoldForLarge extends StatefulWidget {
  const _HoldForLarge({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.child,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_HoldForLarge> createState() => _HoldForLargeState();
}

class _HoldForLargeState extends State<_HoldForLarge> {
  final _large = OverlayPortalController();

  void _hide() {
    if (_large.isShowing) _large.hide();
  }

  @override
  Widget build(BuildContext context) {
    final on =
        MediaQuery.textScalerOf(context).scale(1) > ShellMenu.maxLabelScale;
    return OverlayPortal(
      controller: _large,
      overlayChildBuilder: (context) {
        final t = context.snout;
        return IgnorePointer(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Material(
                color: t.raised,
                shape: PencilRRectBorder(
                    side: BorderSide(color: t.ink, width: 1.8), seed: 'held'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 72, color: t.ink),
                      const SizedBox(height: 12),
                      Text(widget.label,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      // The finger can also be taken away by the phone: then nothing opens.
      child: Listener(
        onPointerUp: (_) => _hide(),
        onPointerCancel: (_) => _hide(),
        child: GestureDetector(
          excludeFromSemantics: true,
          onLongPressStart: on ? (_) => _large.show() : null,
          onLongPressEnd: on
              ? (end) {
                  final box = context.findRenderObject()! as RenderBox;
                  if (box.size.contains(end.localPosition)) widget.onTap();
                }
              : null,
          child: widget.child,
        ),
      ),
    );
  }
}
