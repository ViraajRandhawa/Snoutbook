import 'package:flutter/material.dart';

import 'segmented_control.dart';

/// A labelled single choice for small controlled-vocab fields (Sex, Age, Ear
/// notch, Collar). Shared by the Add Dog form and the profile's edit sheet so
/// the two never drift apart (F006-T4).
///
/// Round 8 (spec G8): a compact row, the label on the left and an equal-width
/// [NotebookSegmented] on the right. With very large text the control drops
/// under the label so neither is cut.
class ChoiceField extends StatelessWidget {
  const ChoiceField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.trailing,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  /// Sits right after the label, e.g. a 44 pt (i) button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final control = NotebookSegmented<String>(
      question: label,
      values: options.keys.toList(),
      labels: options.values.toList(),
      selected: options.containsKey(value) ? value : null,
      onChanged: onChanged,
    );
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label, style: theme.textTheme.bodyLarge)),
        ?trailing,
      ],
    );
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [title, const SizedBox(height: 6), control],
      );
    }
    return Row(
      children: [
        SizedBox(width: 104, child: title),
        const SizedBox(width: 8),
        Expanded(child: control),
      ],
    );
  }
}
