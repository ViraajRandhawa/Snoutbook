import 'package:flutter/material.dart';

import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/snout_tokens.dart';

/// The app's segmented control (round 8 spec G8): closely related choices of
/// equal width, the chosen one under a sliding highlighter thumb. Replaces wrap
/// chips for single choices (Street dog | Pet, Sex, Age, People | Dogs ...).
///
/// [selected] may be null: nothing is chosen yet and no thumb shows. The whole
/// control is 44 pt tall so every segment is a full tap target.
class NotebookSegmented<T> extends StatelessWidget {
  const NotebookSegmented({
    super.key,
    required this.values,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.segmentKeys,
  }) : assert(values.length == labels.length && values.length >= 2);

  final List<T> values;
  final List<String> labels;
  final T? selected;

  /// Null disables the control.
  final ValueChanged<T>? onChanged;

  /// Optional keys, one per segment, for tests and the emulator tour.
  final List<Key>? segmentKeys;

  static const height = 44.0;
  static const _inset = 2.0;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final index = selected == null ? -1 : values.indexOf(selected as T);
    final enabled = onChanged != null;
    final label = Theme.of(context).textTheme.labelLarge!;
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Container(
        height: height,
        padding: const EdgeInsets.all(_inset),
        decoration: BoxDecoration(
          color: t.raised,
          border: Border.all(color: t.rule),
          borderRadius: BorderRadius.circular(10),
        ),
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth / values.length;
          return Stack(
            children: [
              if (index >= 0)
                AnimatedPositioned(
                  duration: AppMotion.durationOf(context, AppSprings.quick),
                  curve: AppMotion.curveOf(context, AppSprings.quick),
                  left: w * index,
                  top: 0,
                  bottom: 0,
                  width: w,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.highlighter,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x26000000),
                          blurRadius: 3,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              Row(
                children: [
                  for (var i = 0; i < values.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: i == index,
                        inMutuallyExclusiveGroup: true,
                        child: GestureDetector(
                          key: segmentKeys?[i],
                          behavior: HitTestBehavior.opaque,
                          onTap: !enabled || i == index
                              ? null
                              : () {
                                  Haptics.selection();
                                  onChanged!(values[i]);
                                },
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 150),
                                  style: label.copyWith(
                                    color: i == index
                                        ? t.onHighlighter
                                        : t.inkMuted,
                                  ),
                                  child: Text(labels[i], maxLines: 1),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        }),
      ),
    );
  }
}
