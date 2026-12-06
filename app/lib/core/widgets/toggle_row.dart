import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/snout_tokens.dart';

/// Every on/off choice in the app (round 7): one plain full-width row, no card
/// or outline, the label on the left, a high-contrast switch of the usual size
/// on the right, and, when given, one line under the label that says what the
/// choice is now ("Shown on the map" / "Hidden from the map"), so nobody has to
/// read the switch's colour to know. Rows whose label already says it leave
/// the line out (the notification kinds, R9-5).
///
/// Never put one inside a collapsed section.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.onText,
    this.offText,
    this.switchKey,
    this.busy = false,
  });

  final String label;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  /// The state line while on, and while off. Null: no line.
  final String? onText;
  final String? offText;

  /// For tests and the emulator tour.
  final Key? switchKey;

  /// Shows a small spinner in place of the state line's icon while saving.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final enabled = onChanged != null && !busy;
    final change = enabled ? () => onChanged!(!value) : null;
    final state = value ? onText : offText;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: enabled,
        // No card (Vortex): the material is only for the tap's ink.
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: change,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label,
                              style: text.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                          if (state != null || busy) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (busy)
                                const Padding(
                                  padding: EdgeInsets.only(right: 6),
                                  child: SizedBox.square(
                                    dimension: 12,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                ),
                              if (state != null)
                                Flexible(
                                  child: Text(
                                    state,
                                    style: text.bodyMedium?.copyWith(
                                      color: value ? t.mintInk : t.inkMuted,
                                      fontWeight: value
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Switch(
                      key: switchKey,
                      value: value,
                      onChanged: enabled ? onChanged : null,
                      activeThumbColor: t.onInk,
                      activeTrackColor: t.ink,
                      inactiveThumbColor: t.ink,
                      inactiveTrackColor: t.paper,
                      trackOutlineColor: WidgetStatePropertyAll(t.ink),
                      trackOutlineWidth: const WidgetStatePropertyAll(2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
