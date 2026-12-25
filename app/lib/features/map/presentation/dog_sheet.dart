import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../dog_profile/presentation/dog_profile_screen.dart';

/// A dog's profile in a sheet over the map (Vortex, build 481): it peeks with
/// the photo and name, drags up to most of the screen, scrolls the profile
/// (Snoutbook 4's [DogProfileBody], not a copy), and a swipe down closes it.
/// The map under it is not touched: same camera, zoom and pins.
class DogSheet extends StatefulWidget {
  const DogSheet({
    super.key,
    required this.dogId,
    required this.name,
    required this.onClose,
    this.bodyBuilder,
    this.action,
  });

  final String dogId;

  /// The pin's name, shown at once while the profile loads.
  final String name;
  final VoidCallback onClose;

  /// A line under the name, from the map (the dog walk's add/remove).
  final Widget? action;

  /// Tests swap the profile (which reads Firestore) for a stand-in.
  final Widget Function(String dogId, ScrollController controller)?
      bodyBuilder;

  static const peek = 0.42;
  static const full = 0.92;

  @override
  State<DogSheet> createState() => _DogSheetState();
}

class _DogSheetState extends State<DogSheet> {
  final _sheet = DraggableScrollableController();
  bool _closing = false;

  @override
  void didUpdateWidget(DogSheet old) {
    super.didUpdateWidget(old);
    if (old.dogId != widget.dogId) _closing = false;
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    widget.onClose();
  }

  bool _onExtent(DraggableScrollableNotification n) {
    if (n.extent <= 0.02) _close();
    return false;
  }

  // The header is not part of the scrolling list, so dragging it moves the
  // sheet by hand.
  void _dragHeader(DragUpdateDetails d, double height) {
    if (!_sheet.isAttached) return;
    _sheet.jumpTo(
        (_sheet.size - d.primaryDelta! / height).clamp(0.0, DogSheet.full));
  }

  void _settleHeader(DragEndDetails d) {
    if (!_sheet.isAttached) return;
    final v = d.primaryVelocity ?? 0;
    final size = _sheet.size;
    final double to;
    // Round 5: closes only on a fling down or below half its peek height;
    // a fling up opens it fully and never past [DogSheet.full].
    if (v > 700 || size < DogSheet.peek * 0.5) {
      to = 0;
    } else if (v < -700) {
      to = DogSheet.full;
    } else {
      to = (size - DogSheet.peek).abs() < (size - DogSheet.full).abs()
          ? DogSheet.peek
          : DogSheet.full;
    }
    unawaited(_sheet.animateTo(to,
        duration: const Duration(milliseconds: 220), curve: Curves.easeOut));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return LayoutBuilder(
      builder: (context, box) =>
          NotificationListener<DraggableScrollableNotification>(
        onNotification: _onExtent,
        child: DraggableScrollableSheet(
          key: const Key('dog-sheet'),
          controller: _sheet,
          initialChildSize: DogSheet.peek,
          minChildSize: 0,
          maxChildSize: DogSheet.full,
          snap: true,
          snapSizes: const [DogSheet.peek],
          // While it slides shut the sheet gets shorter than its header, so
          // its content keeps a minimum height and is clipped instead.
          builder: (context, controller) => ClipRect(
            child: LayoutBuilder(
              builder: (context, c) => OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: 0,
                // Never more than the sheet has when open: the end of the
                // dog would stay below the screen.
                maxHeight: math.max(
                    c.maxHeight,
                    math.min(
                        _minHeight(context), box.maxHeight * DogSheet.full)),
                child: NotebookPaper(
                  child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: t.rule)),
                  ),
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (d) => _dragHeader(d, box.maxHeight),
                        onVerticalDragEnd: _settleHeader,
                        // At the largest text sizes it scrolls, and leaves
                        // the dog some of the sheet.
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight: box.maxHeight * DogSheet.full * 0.7),
                          child: SingleChildScrollView(
                            primary: false,
                            child: _Header(
                              name: widget.name,
                              action: widget.action,
                              onOpen: () =>
                                  context.push('/dog/${widget.dogId}'),
                              onClose: _close,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: widget.bodyBuilder?.call(widget.dogId, controller) ??
                            DogProfileBody(
                              key: ValueKey(widget.dogId),
                              dogId: widget.dogId,
                              scrollController: controller,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Room for the header while the sheet slides shut: a long name can take
  /// three lines at large text sizes.
  static const _minContent = 168.0;

  /// The header's extra row (the dog walk's button or note).
  static const _actionRow = 56.0;

  double _minHeight(BuildContext context) {
    final least = _minContent + (widget.action == null ? 0 : _actionRow);
    return math.max(least, MediaQuery.textScalerOf(context).scale(least));
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.name,
    required this.onOpen,
    required this.onClose,
    this.action,
  });

  final String name;
  final Widget? action;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
      child: Column(
        children: [
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: t.rule,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          LayoutBuilder(builder: (context, box) {
            // Never cut (R9-3): a long name wraps and the header grows.
            final title = Text(
              name,
              key: const Key('dog-sheet-name'),
              style: theme.textTheme.titleMedium,
            );
            final open = TextButton(
              key: const Key('dog-sheet-open'),
              onPressed: onOpen,
              child: const Text('Open full profile'),
            );
            final close = IconButton(
              tooltip: 'Close',
              onPressed: onClose,
              // The hand-drawn close mark (R9-10).
              icon: PencilGlyphIcon(PencilGlyph.close, color: t.ink),
            );
            if (_fitsBeside(context, theme, box.maxWidth)) {
              return Row(children: [Expanded(child: title), open, close]);
            }
            // Too long to sit beside the link in two lines: the name gets
            // the width and the link moves under it.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: title),
                    ),
                    close,
                  ],
                ),
                open,
              ],
            );
          }),
          if (action case final action?)
            Align(alignment: Alignment.centerLeft, child: action),
        ],
      ),
    );
  }

  /// Whether the name fits in two lines beside "Open full profile" and the
  /// close button, without breaking a word.
  bool _fitsBeside(BuildContext context, ThemeData theme, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    TextPainter measure(String text, TextStyle? style,
            [double max = double.infinity]) =>
        TextPainter(
          text: TextSpan(text: text, style: style),
          textScaler: scaler,
          textDirection: dir,
        )..layout(maxWidth: max);
    final link = measure('Open full profile', theme.textTheme.labelLarge);
    // The link's 12 pt side padding, the 48 pt close button, 2 pt spare.
    final room = width - (link.width + 24) - 48 - 2;
    final longest = name
        .split(RegExp(r'\s+'))
        .fold('', (a, w) => w.length > a.length ? w : a);
    final word = measure(longest, theme.textTheme.titleMedium);
    final whole =
        measure(name, theme.textTheme.titleMedium, math.max(1, room));
    final fits = room > 0 &&
        word.width <= room &&
        whole.computeLineMetrics().length <= 2;
    link.dispose();
    word.dispose();
    whole.dispose();
    return fits;
  }
}
