import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../motion/haptics.dart';
import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// A screen with an iOS large title (round 8 spec G6): the title sits in the
/// content in Instrument Serif 34 and collapses into a centred serif 20 title in
/// the bar as you scroll. The back chevron appears by itself on pushed screens.
///
/// Scrolling bounces on every platform (spec §4). Pass [onRefresh] for the iOS
/// pull-to-refresh spinner.
class LargeTitleScaffold extends StatelessWidget {
  const LargeTitleScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.leading,
    this.trailing,
    this.onRefresh,
    this.controller,
    this.bottom,
    this.titleKey,
  });

  final String title;
  final List<Widget> slivers;

  /// Replaces the automatic back chevron (e.g. a Cancel button).
  final Widget? leading;

  /// Bar buttons at the trailing edge (e.g. the Settings gear).
  final Widget? trailing;

  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  /// Pinned under the scroll view (e.g. your own board row).
  final Widget? bottom;

  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final scroll = CustomScrollView(
      controller: controller,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        // Titles grow with Dynamic Type up to twice the size, no further.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 2,
          child: CupertinoSliverNavigationBar(
            // Underlined in one pencil pass (R9-10), the same line every
            // time for one title.
            largeTitle: CustomPaint(
              foregroundPainter: PencilRulePainter(
                seed: 'title-$title',
                color: t.ink,
                width: 1.5,
                amp: 1.2,
                passes: 1,
              ),
              child: Text(title, key: titleKey),
            ),
            leading: leading,
            trailing: trailing,
            // Clear over the grid until content scrolls under it, then
            // frosted paper (iOS 15+ bars, R9-1).
            backgroundColor: t.paper.withValues(alpha: 0.92),
            border: Border(bottom: BorderSide(color: t.rule, width: 0.5)),
            // Several tabs each hold a bar; no shared hero between them.
            transitionBetweenRoutes: false,
          ),
        ),
        if (onRefresh != null)
          CupertinoSliverRefreshControl(
            // The pull that triggers a refresh is felt (spec §4).
            onRefresh: () {
              Haptics.medium();
              return onRefresh!();
            },
          ),
        ...slivers,
      ],
    );
    // Transparent (the theme's): the page's grid paper shows (R9-1).
    return Scaffold(
      body: bottom == null
          ? scroll
          : Stack(
              children: [
                scroll,
                Positioned(left: 0, right: 0, bottom: 0, child: bottom!),
              ],
            ),
    );
  }
}

/// A 44 pt bar button with an icon, for [LargeTitleScaffold.trailing].
class BarIconButton extends StatelessWidget {
  const BarIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: onPressed,
        child: Icon(icon, color: context.snout.ink, size: 24),
      ),
    );
  }
}
