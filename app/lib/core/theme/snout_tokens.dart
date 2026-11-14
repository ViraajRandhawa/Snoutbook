import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Look-specific values the camera-first shell and its loading states use.
///
/// Everything the new pieces paint comes from here, not from literals in the
/// widgets, so the style Vortex picks later (four directions, none chosen yet
/// on 2026-11-14) is a change to [SnoutTokens.cozy] or a new instance, not a
/// rewrite of the screens.
@immutable
class SnoutTokens extends ThemeExtension<SnoutTokens> {
  const SnoutTokens({
    required this.menuBackground,
    required this.menuActive,
    required this.menuIdle,
    required this.menuHeight,
    required this.skeletonBase,
    required this.skeletonHighlight,
    required this.skeletonRadius,
  });

  /// The current look. Restyling means editing this instance.
  static const cozy = SnoutTokens(
    menuBackground: AppColors.biscuit,
    menuActive: AppColors.honey,
    menuIdle: AppColors.mocha,
    menuHeight: 56,
    skeletonBase: AppColors.oat,
    skeletonHighlight: Color(0xFFFDF1E5),
    skeletonRadius: 12,
  );

  final Color menuBackground;
  final Color menuActive;
  final Color menuIdle;

  /// Height of the bottom menu, excluding the phone's safe area.
  final double menuHeight;

  final Color skeletonBase;
  final Color skeletonHighlight;
  final double skeletonRadius;

  @override
  SnoutTokens copyWith({
    Color? menuBackground,
    Color? menuActive,
    Color? menuIdle,
    double? menuHeight,
    Color? skeletonBase,
    Color? skeletonHighlight,
    double? skeletonRadius,
  }) {
    return SnoutTokens(
      menuBackground: menuBackground ?? this.menuBackground,
      menuActive: menuActive ?? this.menuActive,
      menuIdle: menuIdle ?? this.menuIdle,
      menuHeight: menuHeight ?? this.menuHeight,
      skeletonBase: skeletonBase ?? this.skeletonBase,
      skeletonHighlight: skeletonHighlight ?? this.skeletonHighlight,
      skeletonRadius: skeletonRadius ?? this.skeletonRadius,
    );
  }

  @override
  SnoutTokens lerp(ThemeExtension<SnoutTokens>? other, double t) {
    if (other is! SnoutTokens) return this;
    return SnoutTokens(
      menuBackground: Color.lerp(menuBackground, other.menuBackground, t)!,
      menuActive: Color.lerp(menuActive, other.menuActive, t)!,
      menuIdle: Color.lerp(menuIdle, other.menuIdle, t)!,
      menuHeight: _lerpDouble(menuHeight, other.menuHeight, t),
      skeletonBase: Color.lerp(skeletonBase, other.skeletonBase, t)!,
      skeletonHighlight:
          Color.lerp(skeletonHighlight, other.skeletonHighlight, t)!,
      skeletonRadius: _lerpDouble(skeletonRadius, other.skeletonRadius, t),
    );
  }
}

double _lerpDouble(double a, double b, double t) => a + (b - a) * t;

extension SnoutTokensContext on BuildContext {
  /// The app's tokens. Falls back to [SnoutTokens.cozy] when a test builds a
  /// bare [Theme] without them, so no widget throws for a missing extension.
  SnoutTokens get snout =>
      Theme.of(this).extension<SnoutTokens>() ?? SnoutTokens.cozy;
}
