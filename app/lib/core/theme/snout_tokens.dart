import 'package:flutter/material.dart';

/// The field-notebook colour tokens (DESIGN-notebook.md, "Colour tokens"), light
/// ("day page") and dark ("night page").
///
/// Everything a widget paints in the look comes from here, not from literals.
/// Values are final until Vortex changes them: do not invent colours. Every text
/// pair is asserted at WCAG AA in test/core/theme/notebook_contrast_test.dart.
///
/// Round 8 (spec §5, R15): three highlighters of one family, yellow
/// [highlighter], red [tomato] and green [mint], same OKLCH chroma 0.151. They
/// are fills (ink text on them, [onHighlighter]) in both modes; on light paper
/// text in their colour uses the darker [tomatoInk] / [mintInk] /
/// [highlighterInk], on dark paper the highlighter itself.
/// Roles: yellow = primary action, current tab, you, the key photo, 1st place.
/// Mint = success, "dog in frame", points gained, a trusted place, 2nd.
/// Tomato = errors, "check this", destructive, 3rd, streaks.
@immutable
class SnoutTokens extends ThemeExtension<SnoutTokens> {
  const SnoutTokens({
    required this.brightness,
    required this.paper,
    required this.grid,
    required this.raised,
    required this.rule,
    required this.faint,
    required this.ink,
    required this.inkMuted,
    required this.onInk,
    required this.highlighter,
    required this.onHighlighter,
    required this.marker,
    required this.tomato,
    required this.mint,
    required this.tomatoInk,
    required this.mintInk,
    required this.highlighterInk,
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
    faint: Color(0xFFB9BFAA),
    ink: Color(0xFF1E2944),
    inkMuted: Color(0xFF586078),
    onInk: Color(0xFFEDF0E4),
    highlighter: Color(0xFFF5C542),
    // Always light-mode ink on the highlighter, in both modes.
    onHighlighter: Color(0xFF1E2944),
    marker: Color(0xFFF5C542),
    tomato: Color(0xFFFF8476),
    mint: Color(0xFF7BE695),
    tomatoInk: Color(0xFFC51F1C),
    mintInk: Color(0xFF03762D),
    highlighterInk: Color(0xFF7D6004),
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
    faint: Color(0xFF2B3346),
    ink: Color(0xFFE6E9DB),
    inkMuted: Color(0xFF9AA2B5),
    onInk: Color(0xFF12161F),
    highlighter: Color(0xFFF5C542),
    onHighlighter: Color(0xFF1E2944),
    // The yellow would leave the pale ink at 1.4:1.
    marker: Color(0xFF5C4A12),
    tomato: Color(0xFFFF8476),
    mint: Color(0xFF7BE695),
    // On the night page the highlighters themselves read as text (>= 6.8:1).
    tomatoInk: Color(0xFFFF8476),
    mintInk: Color(0xFF7BE695),
    highlighterInk: Color(0xFFF5C542),
    mount: Color(0xFF232A3A),
    tape: Color(0x66F5C542), // highlighter @ 40 %
    skeleton: Color(0xFF1C2232),
    shimmer: Color(0xFF262E42),
    camInk: Color(0xFFF6F2D8),
    menuHeight: 56,
  );

  /// The day page with the phone's Increase Contrast on: words at 7:1 or
  /// more, lines at 3:1 or more, a fainter grid. The highlighters stay.
  static final lightStrong = light.copyWith(
    grid: const Color(0xFFE2E6D7),
    rule: const Color(0xFF6F765F),
    ink: const Color(0xFF111A30),
    onHighlighter: const Color(0xFF111A30),
    inkMuted: const Color(0xFF38405A),
    tomatoInk: const Color(0xFF931210),
    mintInk: const Color(0xFF02501E),
    highlighterInk: const Color(0xFF574300),
  );

  /// The night page with Increase Contrast on.
  static final darkStrong = dark.copyWith(
    grid: const Color(0xFF171C28),
    rule: const Color(0xFF7A849C),
    ink: const Color(0xFFF6F8EE),
    onHighlighter: const Color(0xFF111A30),
    inkMuted: const Color(0xFFC6CCDA),
    tomatoInk: const Color(0xFFFFA196),
    mintInk: const Color(0xFF8FF0A6),
  );

  final Brightness brightness;
  final Color paper;
  final Color grid;
  final Color raised;
  final Color rule;

  /// [rule]'s colour where it has to stay quiet, also with Increase Contrast:
  /// empty ticks beside filled ones, small streets beside main roads.
  final Color faint;
  final Color ink;
  final Color inkMuted;
  final Color onInk;
  final Color highlighter;
  final Color onHighlighter;

  /// The highlighter's band behind words written in [ink].
  final Color marker;

  /// The red highlighter: a fill (3rd place, "check", streaks), ink on top.
  final Color tomato;

  /// The green highlighter: a fill (2nd place, success, points), ink on top.
  final Color mint;

  /// Red text and icons on paper: errors, destructive actions.
  final Color tomatoInk;

  /// Green text and icons on paper: success, gained, "dog in frame".
  final Color mintInk;

  /// Yellow-family text on paper (rare: a "TYPED" chip's label).
  final Color highlighterInk;

  /// The old name for [tomatoInk] (round 1-7); same colour.
  Color get redPencil => tomatoInk;

  /// The old name for [mintInk] (round 1-7); same colour.
  Color get greenInk => mintInk;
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
    Color? faint,
    Color? ink,
    Color? inkMuted,
    Color? onInk,
    Color? highlighter,
    Color? onHighlighter,
    Color? marker,
    Color? tomato,
    Color? mint,
    Color? tomatoInk,
    Color? mintInk,
    Color? highlighterInk,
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
      faint: faint ?? this.faint,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      onInk: onInk ?? this.onInk,
      highlighter: highlighter ?? this.highlighter,
      onHighlighter: onHighlighter ?? this.onHighlighter,
      marker: marker ?? this.marker,
      tomato: tomato ?? this.tomato,
      mint: mint ?? this.mint,
      tomatoInk: tomatoInk ?? this.tomatoInk,
      mintInk: mintInk ?? this.mintInk,
      highlighterInk: highlighterInk ?? this.highlighterInk,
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
      faint: c(faint, other.faint),
      ink: c(ink, other.ink),
      inkMuted: c(inkMuted, other.inkMuted),
      onInk: c(onInk, other.onInk),
      highlighter: c(highlighter, other.highlighter),
      onHighlighter: c(onHighlighter, other.onHighlighter),
      marker: c(marker, other.marker),
      tomato: c(tomato, other.tomato),
      mint: c(mint, other.mint),
      tomatoInk: c(tomatoInk, other.tomatoInk),
      mintInk: c(mintInk, other.mintInk),
      highlighterInk: c(highlighterInk, other.highlighterInk),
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
