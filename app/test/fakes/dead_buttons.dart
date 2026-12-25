import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// The names of the buttons on screen that a screen reader, Voice Control or
/// Switch Control finds but can't press: they are said to be buttons and
/// carry no action. A dimmed button and the choice already made are left out.
///
/// Call `tester.ensureSemantics()` first.
List<String> deadButtons(WidgetTester tester) => [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        if (node.getSemanticsData() case final d
            when d.flagsCollection.isButton &&
                d.flagsCollection.isEnabled != Tristate.isFalse &&
                d.flagsCollection.isSelected != Tristate.isTrue &&
                !d.hasAction(SemanticsAction.tap))
          d.label.isEmpty ? d.tooltip : d.label,
    ];
