import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// One of the app's springs, described the way iOS does: a response [response]
/// (seconds, roughly the period of one swing) and a damping ratio [damping]
/// (1 = no bounce). Round 8 spec §4.
///
/// Use [description] with a [SpringSimulation] (`controller.animateWith`), or
/// [curve] + [duration] with implicit widgets (`AnimatedScale`, `AnimatedSlide`).
@immutable
class AppSpring {
  const AppSpring(this.name, {required this.response, required this.damping});

  final String name;

  /// Seconds.
  final double response;

  /// 0 < damping <= 1.
  final double damping;

  /// `stiffness = (2π / response)²`, mass 1.
  double get stiffness => math.pow(2 * math.pi / response, 2).toDouble();

  SpringDescription get description => SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: stiffness,
        ratio: damping,
      );

  /// How long until the motion is within 0.5 % of its target and stays there:
  /// the envelope `e^(-ζωt)` falls to 1/200.
  Duration get duration {
    final omega = 2 * math.pi / response;
    final seconds = math.log(200) / (damping * omega);
    return Duration(microseconds: (seconds * 1e6).round());
  }

  /// The spring as a [Curve] over [duration], for implicit animations. It may
  /// pass 1.0 (overshoot) on the way, as a spring does.
  Curve get curve => _SpringCurve(this);

  @override
  String toString() => 'AppSpring($name, R $response, d $damping)';
}

/// The named springs of spec §4. Change the numbers here, nowhere else.
abstract final class AppSprings {
  /// Button press and release, the shutter.
  static const snappy = AppSpring('snappy', response: 0.25, damping: 0.70);

  /// Segmented thumb, chips, toggles.
  static const quick = AppSpring('quick', response: 0.30, damping: 0.80);

  /// Stagger-ins, sheets settling, chip width.
  static const smooth = AppSpring('smooth', response: 0.40, damping: 0.85);

  /// Photo into the filmstrip, the picked photo growing.
  static const hero = AppSpring('hero', response: 0.45, damping: 0.82);

  /// Podium rise, medal, points pop.
  static const bouncy = AppSpring('bouncy', response: 0.55, damping: 0.70);

  /// The celebration photo landing.
  static const drop = AppSpring('drop', response: 0.50, damping: 0.65);

  static const all = [snappy, quick, smooth, hero, bouncy, drop];
}

class _SpringCurve extends Curve {
  _SpringCurve(this.spring)
      : _sim = SpringSimulation(spring.description, 0, 1, 0),
        _seconds = spring.duration.inMicroseconds / 1e6;

  final AppSpring spring;
  final SpringSimulation _sim;
  final double _seconds;

  // Curve.transform already returns 0 and 1 exactly at the ends.
  @override
  double transformInternal(double t) => _sim.x(t * _seconds);
}

/// Reduce Motion (spec G15): springs become short fades, no confetti, no rises.
abstract final class AppMotion {
  /// The fade that replaces a movement when Reduce Motion is on.
  static const reducedFade = Duration(milliseconds: 150);

  /// True when the person asked the phone for less motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [spring]'s duration, or [reducedFade] under Reduce Motion.
  static Duration durationOf(BuildContext context, AppSpring spring) =>
      reduced(context) ? reducedFade : spring.duration;

  /// [spring]'s curve, or a plain ease under Reduce Motion.
  static Curve curveOf(BuildContext context, AppSpring spring) =>
      reduced(context) ? Curves.easeOut : spring.curve;
}
