import 'package:flutter/material.dart';

/// The field-notebook colour tokens (DESIGN-notebook.md, "Colour tokens"), light
/// ("day page") and dark ("night page").
///
/// Everything a widget paints in the look comes from here, not from literals.
/// Values are final until Vortex changes them: do not invent colours. Every text
/// pair is asserted at WCAG AA in test/core/theme/notebook_contrast_test.dart.
@immutable
class SnoutTokens extends ThemeExtension<SnoutTokens> {
  const SnoutTokens({
    required this.brightness,
    required this.paper,
    required this.grid,
    required this.raised,
    required this.rule,
    required this.ink,
    required this.inkMuted,
    required this.onInk,
    required this.highlighter,
    required this.onHighlighter,
    required this.redPencil,
    required this.greenInk,
    required this.mount,
    required this.tape,
    required this.skeleton,
    required this.shimmer,
    required this.camInk,
    required this.menuHeight,
  });

  /// Light: the day page.
  static const light = SnoutTokens(
    brightness: Brightness.light,
    paper: Color(0xFFEDF0E4),
    grid: Color(0xFFD7DCCB),
    raised: Color(0xFFF7F8F1),
    rule: Color(0xFFB9BFAA),
    ink: Color(0xFF1E2944),
    inkMuted: Color(0xFF586078),
    onInk: Color(0xFFEDF0E4),
    highlighter: Color(0xFFF5C542),
    // Always light-mode ink on the highlighter, in both modes.
    onHighlighter: Color(0xFF1E2944),
    redPencil: Color(0xFFB43A2A),
    greenInk: Color(0xFF2F6B4F),
    mount: Color(0xFFFBFBF6),
    tape: Color(0x8CF5C542), // highlighter @ 55 %
    skeleton: Color(0xFFD5D9C8),
    shimmer: Color(0xFFE6E9DA),
    camInk: Color(0xFFF6F2D8),
    menuHeight: 56,
  );

  /// Dark: the night page.
  static const dark = SnoutTokens(
    brightness: Brightness.dark,
    paper: Color(0xFF12161F),
    grid: Color(0xFF1B2130),
    raised: Color(0xFF1A2030),
    rule: Color(0xFF2B3346),
    ink: Color(0xFFE6E9DB),
    inkMuted: Color(0xFF9AA2B5),
    onInk: Color(0xFF12161F),
    highlighter: Color(0xFFF5C542),
    onHighlighter: Color(0xFF1E2944),
    redPencil: Color(0xFFF0806E),
    greenInk: Color(0xFF7CC4A0),
    mount: Color(0xFF232A3A),
    tape: Color(0x66F5C542), // highlighter @ 40 %
    skeleton: Color(0xFF1C2232),
    shimmer: Color(0xFF262E42),
    camInk: Color(0xFFF6F2D8),
    menuHeight: 56,
  );

  final Brightness brightness;
  final Color paper;
  final Color grid;
  final Color raised;
  final Color rule;
  final Color ink;
  final Color inkMuted;
  final Color onInk;
  final Color highlighter;
  final Color onHighlighter;
  final Color redPencil;
  final Color greenInk;
  final Color mount;
  final Color tape;
  final Color skeleton;
  final Color shimmer;
  final Color camInk;

  /// Height of the bottom menu, excluding the phone's safe area.
  final double menuHeight;

  /// Pick the pair for the brightness the app is showing.
  static SnoutTokens of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  @override
  SnoutTokens copyWith({
    Brightness? brightness,
    Color? paper,
    Color? grid,
    Color? raised,
    Color? rule,
    Color? ink,
    Color? inkMuted,
    Color? onInk,
    Color? highlighter,
    Color? onHighlighter,
    Color? redPencil,
    Color? greenInk,
    Color? mount,
    Color? tape,
    Color? skeleton,
    Color? shimmer,
    Color? camInk,
    double? menuHeight,
  }) {
    return SnoutTokens(
      brightness: brightness ?? this.brightness,
      paper: paper ?? this.paper,
      grid: grid ?? this.grid,
      raised: raised ?? this.raised,
      rule: rule ?? this.rule,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      onInk: onInk ?? this.onInk,
      highlighter: highlighter ?? this.highlighter,
      onHighlighter: onHighlighter ?? this.onHighlighter,
      redPencil: redPencil ?? this.redPencil,
      greenInk: greenInk ?? this.greenInk,
      mount: mount ?? this.mount,
      tape: tape ?? this.tape,
      skeleton: skeleton ?? this.skeleton,
      shimmer: shimmer ?? this.shimmer,
      camInk: camInk ?? this.camInk,
      menuHeight: menuHeight ?? this.menuHeight,
    );
  }

  @override
  SnoutTokens lerp(ThemeExtension<SnoutTokens>? other, double t) {
    if (other is! SnoutTokens) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return SnoutTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      paper: c(paper, other.paper),
      grid: c(grid, other.grid),
      raised: c(raised, other.raised),
      rule: c(rule, other.rule),
      ink: c(ink, other.ink),
      inkMuted: c(inkMuted, other.inkMuted),
      onInk: c(onInk, other.onInk),
      highlighter: c(highlighter, other.highlighter),
      onHighlighter: c(onHighlighter, other.onHighlighter),
      redPencil: c(redPencil, other.redPencil),
      greenInk: c(greenInk, other.greenInk),
      mount: c(mount, other.mount),
      tape: c(tape, other.tape),
      skeleton: c(skeleton, other.skeleton),
      shimmer: c(shimmer, other.shimmer),
      camInk: c(camInk, other.camInk),
      menuHeight: menuHeight,
    );
  }
}

extension SnoutTokensContext on BuildContext {
  /// The app's tokens for the brightness in effect. Falls back to the matching
  /// pair when a test builds a bare [Theme] without the extension.
  SnoutTokens get snout {
    final brightness = Theme.of(this).brightness;
    return Theme.of(this).extension<SnoutTokens>() ??
        SnoutTokens.of(brightness);
  }
}
