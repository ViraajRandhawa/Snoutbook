import 'package:flutter/material.dart';

/// TRANSITIONAL. The cozy palette's old names, pointed at the field-notebook
/// day-page values so the screens still compile during the restyle.
///
/// These are light-only constants: they do not follow the brightness. Each
/// widget moves to `context.snout` (see snout_tokens.dart) in the restyle, and
/// this class is deleted when the last usage is gone. Do not add new names here.
abstract final class AppColors {
  static const cream = Color(0xFFEDF0E4); // paper
  static const biscuit = Color(0xFFF7F8F1); // raised
  static const oat = Color(0xFFF7F8F1); // raised (fields)
  static const cocoa = Color(0xFF1E2944); // ink
  static const mocha = Color(0xFF586078); // inkMuted
  static const sand = Color(0xFFB9BFAA); // rule

  static const honey = Color(0xFFF5C542); // highlighter
  static const honeySoft = Color(0xFFD7DCCB); // grid
  static const sage = Color(0xFF2F6B4F); // greenInk
  static const sageSoft = Color(0xFFD7DCCB); // grid
  static const blush = Color(0xFFB43A2A); // redPencil
  static const blushSoft = Color(0xFFD7DCCB); // grid
  static const clover = Color(0xFF2F6B4F); // greenInk
  static const danger = Color(0xFFB43A2A); // redPencil
}
