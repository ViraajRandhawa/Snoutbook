import 'package:flutter/material.dart';

import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/snout_tokens.dart';
import 'notebook/pencil.dart';

/// The app's segmented control (round 8 spec G8): closely related choices of
/// equal width, the chosen one under a sliding highlighter thumb, all inside a
/// pencil loop with the thumb a highlighter stroke (R9-10). Replaces wrap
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
    this.question,
    this.segmentKeys,
    this.seed,
  }) : assert(values.length == labels.length && values.length >= 2);

  final List<T> values;
  final List<String> labels;
  final T? selected;

  /// What is being chosen ("Collar"), said after each choice: "Yes, Collar".
  /// Without it a screen reader hears a row of Yes and No with no question.
  final String? question;

  /// Null disables the control.
  final ValueChanged<T>? onChanged;

  /// Optional keys, one per segment, for tests and the emulator tour.
  final List<Key>? segmentKeys;

  /// Seeds the pencil; defaults to the labels.
  final Object? seed;

  /// The word on screen first, which is what Voice Control goes by.
  String _spoken(String label) =>
      [label == '?' ? 'Not sure' : label, ?question].join(', ');

  static const height = 44.0;
  static const _inset = 3.0;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final index = selected == null ? -1 : values.indexOf(selected as T);
    final enabled = onChanged != null;
    final label = Theme.of(context).textTheme.labelLarge!;
    final s = seed ?? labels.join('|');
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: CustomPaint(
        foregroundPainter: PencilPainter(
          seed: 'seg-$s',
          color: t.ink,
          shape: PencilShape.rect,
          radius: 10,
          width: 1.4,
          amp: 1,
        ),
        child: Container(
          height: height,
          // The inset is the thumb's: each segment is tapped over the full 44.
          padding: const EdgeInsets.symmetric(horizontal: _inset),
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth / values.length;
            return Stack(
              children: [
                if (index >= 0)
                  AnimatedPositioned(
                    duration: AppMotion.durationOf(context, AppSprings.quick),
                    curve: AppMotion.curveOf(context, AppSprings.quick),
                    left: w * index,
                    top: _inset,
                    bottom: _inset,
                    width: w,
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                      child: ExcludeSemantics(
                        child: PencilBand(
                          seed: 'thumb-$s',
                          color: t.highlighter,
                        ),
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
                          label: _spoken(labels[i]),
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
                                    child: ExcludeSemantics(
                                        child: Text(labels[i], maxLines: 1)),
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
      ),
    );
  }
}
