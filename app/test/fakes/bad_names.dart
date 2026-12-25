import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// What is wrong with the names of the controls on screen, for somebody who
/// goes by the name alone (VoiceOver, TalkBack, "tap Yes" in Voice Control):
/// no name, a name two controls share, or words said twice in one name.
///
/// Call `tester.ensureSemantics()` first.
List<String> badNames(WidgetTester tester) {
  final wrong = <String>[];
  final seen = <String>{};
  for (final node in tester.semantics.simulatedAccessibilityTraversal()) {
    final d = node.getSemanticsData();
    final control = d.hasAction(SemanticsAction.tap) ||
        d.flagsCollection.isButton ||
        d.flagsCollection.isTextField ||
        (d.customSemanticsActionIds?.isNotEmpty ?? false);
    if (!control || d.flagsCollection.isHidden) continue;
    final name = d.label.isEmpty ? d.tooltip : d.label;
    final lines = [
      for (final l in name.split('\n'))
        if (l.trim().isNotEmpty) l.trim().toLowerCase(),
    ];
    if (!name.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) {
      wrong.add('no name: "$name" at ${node.rect.size}'
          '${d.flagsCollection.isSelected == Tristate.isTrue ? ' (chosen)' : ''}');
    } else if (!seen.add(name)) {
      wrong.add('two named "$name"');
    }
    if (lines.toSet().length < lines.length) wrong.add('said twice: "$name"');
  }
  return wrong;
}
