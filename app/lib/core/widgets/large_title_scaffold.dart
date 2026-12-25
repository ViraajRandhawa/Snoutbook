import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/haptics.dart';
import '../theme/snout_tokens.dart';
import 'heading.dart';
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
    // A tab's first screen has no back button, so no bar row to hold one.
    final onFirstScreen =
        leading == null && !(ModalRoute.of(context)?.canPop ?? false);
    final scroll = CustomScrollView(
      controller: controller,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        // Titles grow with Dynamic Type up to twice the size, no further.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 2,
          child: onFirstScreen
              ? _RootTitleBar(
                  title: title,
                  titleKey: titleKey,
                  trailing: trailing,
                )
              : CupertinoSliverNavigationBar(
                  largeTitle: _underlined(t, title, titleKey),
                  // Flutter's own back button, as one node: by itself the bar
                  // puts the name "Back" on one and the tap on another.
                  leading: leading ??
                      const MergeSemantics(
                          child: CupertinoNavigationBarBackButton()),
                  // The bar moves a leading of ours 16 in, its own arrow not.
                  padding: leading == null
                      ? const EdgeInsetsDirectional.only(end: 16)
                      : null,
                  trailing: trailing,
                  // Clear over the grid until content scrolls under it, then
                  // frosted paper (iOS 15+ bars, R9-1).
                  backgroundColor: t.paper.withValues(alpha: 0.92),
                  border:
                      Border(bottom: BorderSide(color: t.rule, width: 0.5)),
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

/// The title, underlined in one pencil pass (R9-10), the same line every time
/// for one title.
Widget _underlined(SnoutTokens t, String title, Key? key) => CustomPaint(
      foregroundPainter: PencilRulePainter(
        seed: 'title-$title',
        color: t.ink,
        width: 1.5,
        amp: 1.2,
        passes: 1,
      ),
      child: Text(title, key: key),
    );

/// The large title of a screen with no back button. The iOS bar keeps an empty
/// 44 pt row above its large title; here the title starts just under the status
/// bar, [trailing] sits on its line, and scrolling still collapses it into the
/// centred small title.
class _RootTitleBar extends StatelessWidget {
  const _RootTitleBar({required this.title, this.titleKey, this.trailing});

  final String title;
  final Key? titleKey;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final style = CupertinoTheme.of(context).textTheme;
    final top = MediaQuery.paddingOf(context).top;
    final line = MediaQuery.textScalerOf(context)
        .scale(style.navLargeTitleTextStyle.fontSize ?? 34);
    return SliverPersistentHeader(
      pinned: true,
      delegate: _RootTitleDelegate(
        top: top,
        large: math.max(52, line * 1.3 + 8),
        title: title,
        titleKey: titleKey,
        trailing: trailing,
        tokens: t,
        largeStyle: style.navLargeTitleTextStyle,
        smallStyle: style.navTitleTextStyle,
      ),
    );
  }
}

class _RootTitleDelegate extends SliverPersistentHeaderDelegate {
  _RootTitleDelegate({
    required this.top,
    required this.large,
    required this.title,
    required this.titleKey,
    required this.trailing,
    required this.tokens,
    required this.largeStyle,
    required this.smallStyle,
  });

  /// The status bar or notch: nothing is drawn in it.
  final double top;

  /// The height of the large title's row.
  final double large;

  final String title;
  final Key? titleKey;
  final Widget? trailing;
  final SnoutTokens tokens;
  final TextStyle largeStyle;
  final TextStyle smallStyle;

  static const _bar = 44.0;

  @override
  double get minExtent => top + _bar;

  @override
  double get maxExtent => top + large + 4;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final collapsed = shrinkOffset >= maxExtent - minExtent;
    final under = collapsed || overlapsContent;
    final content = DecoratedBox(
      decoration: BoxDecoration(
        // Clear over the grid until content scrolls under it (R9-1).
        color: under ? tokens.paper.withValues(alpha: 0.92) : null,
        border: under
            ? Border(bottom: BorderSide(color: tokens.rule, width: 0.5))
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: Stack(
          children: [
            if (collapsed)
              Positioned(
                top: 0,
                left: 72,
                right: 72,
                height: _bar,
                child: Center(
                  child: Heading(Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: smallStyle,
                  )),
                ),
              )
            else
              Positioned(
                left: 16,
                right: trailing == null ? 16 : 96,
                top: 4,
                height: large,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Semantics(
                      header: true,
                      child: DefaultTextStyle(
                        style: largeStyle,
                        maxLines: 1,
                        child: _underlined(tokens, title, titleKey),
                      ),
                    ),
                  ),
                ),
              ),
            if (trailing != null)
              Positioned(
                top: 0,
                right: 12,
                height: _bar,
                child: Center(child: trailing),
              ),
          ],
        ),
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: under
          ? ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: content,
              ),
            )
          : content,
    );
  }

  @override
  bool shouldRebuild(_RootTitleDelegate old) => true;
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
    // One node: CupertinoButton is a button of its own, which left the name
    // on one and the tap on another.
    return MergeSemantics(
      child: Semantics(
        label: label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          onPressed: onPressed,
          child: Icon(icon, color: context.snout.ink, size: 24),
        ),
      ),
    );
  }
}
