import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/format/text_limits.dart';

void main() {
  // Postgres char_length counts code points; these are the cases where Dart's
  // length and Flutter's maxLength count differently (M4).
  const hindi = 'क्षत्रिय'; // 8 code points, fewer visible letters
  const dog = '🐕'; // 1 code point, 2 UTF-16 units

  test('counts runes, as the database does', () {
    expect(runeLength(hindi), 8);
    expect(runeLength(dog * 3), 3);
    expect((dog * 3).length, 6, reason: "Dart's length is not the rule");
  });

  test('clampRunes cuts at runes and never splits an emoji', () {
    expect(clampRunes(dog * 5, 3), dog * 3);
    expect(runeLength(clampRunes('क' * 70, kMaxPlaceLength)), kMaxPlaceLength);
    expect(clampRunes('Indiranagar', 60), 'Indiranagar');
    expect(clampRunes('${'a' * 59} b', 60), 'a' * 59);
  });

  test('the formatter stops typing and pasting at the limit', () {
    const f = RuneLimitFormatter(4);
    TextEditingValue type(String old, String now) =>
        f.formatEditUpdate(TextEditingValue(text: old), TextEditingValue(text: now));
    expect(type('', 'abcd').text, 'abcd');
    expect(type('abcd', 'abcde').text, 'abcd');
    expect(type('', '$dog$dog$dog$dog$dog').text, dog * 4);
    expect(runeLength(type('', hindi).text), 4);
  });

  test('typing in the middle of a full field changes nothing', () {
    const f = RuneLimitFormatter(4);
    const full = TextEditingValue(
        text: 'abcd', selection: TextSelection.collapsed(offset: 2));
    final out = f.formatEditUpdate(
        full,
        const TextEditingValue(
            text: 'abXcd', selection: TextSelection.collapsed(offset: 3)));
    expect(out.text, 'abcd');
    expect(out.selection.baseOffset, 2);
  });

  test('the formatter leaves a word being composed alone', () {
    const f = RuneLimitFormatter(2);
    const composing = TextEditingValue(
        text: 'abc', composing: TextRange(start: 1, end: 3));
    expect(f.formatEditUpdate(TextEditingValue.empty, composing).text, 'abc');
  });

  test('the counter shows from 80% of the limit', () {
    expect(runeCounterText('a' * 31, 40), '');
    expect(runeCounterText('a' * 32, 40), '32 / 40');
    expect(runeCounterText(hindi * 5, 40), '40 / 40');
  });
}
