import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The smallest iPhone screen the app runs on, with the phone's text at its
/// largest: whatever fits here fits everywhere.
void smallPhoneLargestText(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 3.1;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Every letter of [words] is on the screen: no "…", nothing outside its own
/// box, and no word broken in two.
void expectWhole(WidgetTester tester, String words) {
  final p = tester.renderObject<RenderParagraph>(find.descendant(
      of: find.text(words), matching: find.byType(RichText)));
  expect(p.didExceedMaxLines, isFalse, reason: '"$words" ends in "…"');
  final width = p.size.width;
  expect(p.getMaxIntrinsicHeight(width), lessThanOrEqualTo(p.size.height + 1),
      reason: '"$words" is higher than its box');
  var at = 0;
  for (final word in words.split(' ')) {
    final tops = {
      for (final box in p.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + word.length)))
        box.top.round(),
    };
    expect(tops, hasLength(1), reason: '"$word" is broken in two');
    at += word.length + 1;
  }
}
