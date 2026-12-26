import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

Iterable<String> _names(WidgetTester tester, bool Function(SemanticsData d) of) =>
    tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.getSemanticsData())
        .where(of)
        .map((d) => d.label);

/// What the phone says by itself when it comes on screen or changes.
///
/// Call `tester.ensureSemantics()` first, as for the others.
List<String> announced(WidgetTester tester) =>
    [..._names(tester, (d) => d.flagsCollection.isLiveRegion)];

/// The headings a screen reader can jump between.
List<String> headings(WidgetTester tester) =>
    [..._names(tester, (d) => d.flagsCollection.isHeader)];

/// Everything that can be tapped but isn't said to be a button (or a field,
/// a switch or a link).
List<String> unmarkedButtons(WidgetTester tester) => [
      ..._names(
          tester,
          (d) =>
              d.hasAction(SemanticsAction.tap) &&
              !d.flagsCollection.isButton &&
              !d.flagsCollection.isTextField &&
              !d.flagsCollection.isLink),
    ];

/// Everything a screen reader says, in the order it is reached.
List<String> spoken(WidgetTester tester) =>
    [..._names(tester, (d) => d.label.trim().isNotEmpty)];
