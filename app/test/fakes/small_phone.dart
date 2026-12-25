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
