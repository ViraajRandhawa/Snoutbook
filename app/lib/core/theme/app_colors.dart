import 'package:flutter/material.dart';

/// The cozy palette — the app's colour vocabulary in one place.
///
/// Replaces the original teal utility scheme (2026-07-15). The brief: Snoutbook is
/// an app about dogs, and a sterile clinical surface is the wrong emotional
/// register for "you just met a street dog and want to know who they are".
///
/// The palette is built from warm, edible neutrals (cream, biscuit, cocoa) lit
/// by a honey-amber primary, with sage and blush as companions. Nothing is pure
/// white, nothing is pure black, and nothing is fully saturated — that trio is
/// what reads as "cosy" rather than "corporate".
///
/// Constraint that outranks cuteness: **[AppColors.danger] and the safety
/// affordances stay legible.** [Principle 2](docs/01-product/product-principles.md)
/// — a warning about a street dog must never be softened into invisibility.
abstract final class AppColors {
  // --- Neutrals: warm, never grey ---------------------------------------

  /// App background. A warm cream — the "paper" everything sits on.
  static const cream = Color(0xFFFFF6EC);

  /// Raised surfaces (cards, sheets). Off-white, still warm.
  static const biscuit = Color(0xFFFFFFFF);

  /// Recessed/quiet surfaces — input fills, message bubbles from others.
  static const oat = Color(0xFFF6E9DA);

  /// Primary text. A soft cocoa; pure black is harsh on cream.
  static const cocoa = Color(0xFF4B3A31);

  /// Secondary text.
  static const mocha = Color(0xFF8A7364);

  /// Hairlines and dividers.
  static const sand = Color(0xFFE6D5C3);

  // --- Accents ----------------------------------------------------------

  /// Primary. Honey amber — warm, energetic, the "scan" colour.
  static const honey = Color(0xFFE07A3F);
  static const honeySoft = Color(0xFFFFE2C9);

  /// Secondary. Sage — calm, natural, the "chat" colour.
  static const sage = Color(0xFF7C9A72);
  static const sageSoft = Color(0xFFDFEBD8);

  /// Tertiary. Blush terracotta — the "register / affection" colour.
  static const blush = Color(0xFFE0736E);
  static const blushSoft = Color(0xFFFFDBD8);

  // --- Semantic ---------------------------------------------------------

  /// Success / confident match.
  static const clover = Color(0xFF4F8A5B);

  /// Warnings and destructive actions. Deliberately the most saturated colour
  /// in the palette: cosiness stops where safety starts.
  static const danger = Color(0xFFC0392B);
}
