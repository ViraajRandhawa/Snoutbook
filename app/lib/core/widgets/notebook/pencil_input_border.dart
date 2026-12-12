import 'package:flutter/material.dart';

import 'pencil.dart';

/// A text field on the notebook page (R9-10, handdrawn.html "Text fields"):
/// no box, two pencil passes under the text. The [borderSide] gives the
/// pencil's colour and width, so the theme sets one per state: ink when
/// focused, muted when not, tomatoInk on error. The line is cached per field
/// width and [seed].
class PencilUnderlineInputBorder extends InputBorder {
  const PencilUnderlineInputBorder({
    super.borderSide = const BorderSide(),
    this.seed = 'field',
    this.amp = 0.8,
  });

  final Object seed;

  /// The wobble, in points.
  final double amp;

  @override
  bool get isOutline => false;

  @override
  EdgeInsetsGeometry get dimensions =>
      EdgeInsets.only(bottom: borderSide.width + amp);

  @override
  PencilUnderlineInputBorder copyWith({
    BorderSide? borderSide,
    Object? seed,
    double? amp,
  }) =>
      PencilUnderlineInputBorder(
        borderSide: borderSide ?? this.borderSide,
        seed: seed ?? this.seed,
        amp: amp ?? this.amp,
      );

  @override
  PencilUnderlineInputBorder scale(double t) => PencilUnderlineInputBorder(
        borderSide: borderSide.scale(t),
        seed: seed,
        amp: amp * t,
      );

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => Path()
    ..addRect(
      Rect.fromLTWH(
        rect.left,
        rect.top,
        rect.width,
        (rect.height - borderSide.width).clamp(0.0, double.infinity),
      ),
    );

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRect(rect);

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) {
    canvas.drawRect(rect, paint);
  }

  @override
  bool get preferPaintInterior => true;

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is PencilUnderlineInputBorder) {
      return copyWith(borderSide: BorderSide.lerp(a.borderSide, borderSide, t));
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is PencilUnderlineInputBorder) {
      return copyWith(borderSide: BorderSide.lerp(borderSide, b.borderSide, t));
    }
    return super.lerpTo(b, t);
  }

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    if (borderSide.style == BorderStyle.none || rect.width <= 0) return;
    final y = rect.bottom - borderSide.width / 2;
    canvas.save();
    // The cached line is built at x 0..width; move it to the field.
    canvas.translate(rect.left, y);
    Pencil.strokeRule(
      canvas,
      0,
      rect.width,
      0,
      seed: seed,
      color: borderSide.color,
      width: borderSide.width,
      amp: amp,
    );
    canvas.restore();
  }

  @override
  bool operator ==(Object other) =>
      other is PencilUnderlineInputBorder &&
      other.borderSide == borderSide &&
      other.seed == seed &&
      other.amp == amp;

  @override
  int get hashCode => Object.hash(borderSide, seed, amp);
}
