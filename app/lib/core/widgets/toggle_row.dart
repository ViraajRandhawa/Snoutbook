import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/snout_tokens.dart';

/// Every on/off choice in the app (round 7): one full-width row, the label on
/// the left, a large high-contrast switch on the right, and one line under the
/// label that says what the choice is now ("Shown on the map" / "Hidden from
/// the map"), so nobody has to read the switch's colour to know.
///
/// Never put one inside a collapsed section.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onText,
    required this.offText,
    this.switchKey,
    this.busy = false,
  });

  final String label;
  final bool value;

  /// Null disables the row.
  final ValueChanged<bool>? onChanged;

  /// The state line while on, and while off.
  final String onText;
  final String offText;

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
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: enabled,
        child: Material(
          color: t.raised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: value ? t.ink : t.rule, width: value ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: change,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.m, vertical: AppSpace.s),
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
                              Flexible(
                                child: Text(
                                  value ? onText : offText,
                                  style: text.bodyMedium?.copyWith(
                                    color: value ? t.greenInk : t.inkMuted,
                                    fontWeight: value
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    Transform.scale(
                      scale: 1.25,
                      child: Switch(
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
