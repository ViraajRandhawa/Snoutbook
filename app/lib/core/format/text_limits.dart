import 'package:flutter/services.dart';

/// Text limits as the database counts them: `char_length` counts code
/// points (runes). Dart's `length` counts UTF-16 units and a TextField's
/// `maxLength` counts what the eye sees (grapheme clusters), so a Hindi or
/// Tamil name the field let through could still be refused on save (M4).

const kMaxNameLength = 40;
const kMaxNotesLength = 280;

/// Area and city, `dogs.area_label` / `dogs.city` (H4).
const kMaxPlaceLength = 60;

int runeLength(String s) => s.runes.length;

/// [s] cut to at most [max] runes, never mid surrogate pair.
String clampRunes(String s, int max) {
  if (s.runes.length <= max) return s;
  return String.fromCharCodes(s.runes.take(max)).trimRight();
}

/// Stops typing and pasting at [max] runes. Use with a TextField whose own
/// `maxLength` is left out (it counts something else) and [runeCounter].
class RuneLimitFormatter extends TextInputFormatter {
  const RuneLimitFormatter(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    if (runeLength(newValue.text) <= max) return newValue;
    // Composing input (Indic keyboards, IMEs) is left alone until done.
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    // Already full: the edit is refused, so typing in the middle can't push
    // the last character off the end (as LengthLimitingTextInputFormatter).
    if (runeLength(oldValue.text) >= max) return oldValue;
    final text = String.fromCharCodes(newValue.text.runes.take(max));
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// A field's `counterText` in runes: "38 / 40" from 80% of [max] on, ''
/// (no counter) below it.
String runeCounterText(String text, int max) {
  final n = runeLength(text);
  return n < max * 0.8 ? '' : '$n / $max';
}
