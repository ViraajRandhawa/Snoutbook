import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/snout_tokens.dart';
import 'notebook/notebook_paper.dart';
import 'notebook/pencil.dart';

/// The top corner radius of every sheet.
const sheetRadius = 14.0;

/// Builds a sheet's content. Give [scroll] to the sheet's one scrolling list
/// (ListView, SingleChildScrollView, CustomScrollView): pulling that list
/// down from its top then drags the sheet, exactly like the handle does.
typedef SpringSheetBuilder = Widget Function(
    BuildContext context, ScrollController scroll);

/// Every bottom sheet in the app (round 5, Vortex: "a fast swipe up must
/// never close it"). Shows [builder] in a modal sheet that:
///
/// * closes only on a downward fling faster than [SpringSheet.flingSpeed],
///   or a drag down past half its height ([SpringSheet.closeFraction]);
/// * springs back to fully open on any other release;
/// * never moves above fully open, so a fast swipe up does nothing to it.
///
/// [heightFactor] fixes the sheet at that share of the screen (lists,
/// forms); null lets it hug its content, up to [SpringSheet.maxFactor].
/// The sheet lifts above the keyboard by itself.
Future<T?> showSpringSheet<T>({
  required BuildContext context,
  required SpringSheetBuilder builder,
  double? heightFactor,
  bool isDismissible = true,
  bool useRootNavigator = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: isDismissible,
    // Read out for the dimmed part above the sheet, which closes it too.
    barrierLabel: 'Outside the sheet',
    useRootNavigator: useRootNavigator,
    // The sheet drags itself; the stock drag would close on any release
    // below its midpoint and fight the spring.
    enableDrag: false,
    showDragHandle: false,
    // The sheet brings its own grid paper, which moves with the drag (R9-1).
    backgroundColor: Colors.transparent,
    builder: (context) => SpringSheet(
      heightFactor: heightFactor,
      builder: builder,
    ),
  );
}

/// The draggable body of [showSpringSheet]. Public so a test can pump it
/// alone; [onClose] defaults to popping the sheet's route.
class SpringSheet extends StatefulWidget {
  const SpringSheet({
    required this.builder,
    this.heightFactor,
    this.onClose,
    super.key,
  });

  final SpringSheetBuilder builder;
  final double? heightFactor;
  final VoidCallback? onClose;

  /// A release moving down faster than this (logical px/s) closes the sheet.
  static const flingSpeed = 700.0;

  /// A release this far down (a share of the sheet's height) closes it.
  static const closeFraction = 0.5;

  /// The tallest a content-hugging sheet gets, as a share of the screen.
  static const maxFactor = 0.9;

  /// Critically damped: back to open quickly, with no wobble past the top.
  static final spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
    ratio: 1,
  );

  @override
  State<SpringSheet> createState() => SpringSheetState();
}

class SpringSheetState extends State<SpringSheet>
    with SingleTickerProviderStateMixin {
  /// How far below fully open the sheet is, in logical pixels. Never < 0.
  late final AnimationController _offset =
      AnimationController.unbounded(vsync: this)..addListener(_clampTop);
  late final _scroll = _SheetScrollController(this);
  final _body = GlobalKey();
  bool _closing = false;

  /// For tests: how far the sheet sits below fully open.
  double get offset => _offset.value;

  @override
  void dispose() {
    _scroll.dispose();
    _offset.dispose();
    super.dispose();
  }

  // A spring started with an upward push may cross the top on its way back:
  // the sheet stops at fully open rather than leaving its place.
  void _clampTop() {
    if (_offset.value < 0) {
      _offset
        ..stop()
        ..value = 0;
    }
  }

  double get _height {
    final box = _body.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.hasSize ? box.size.height : 1;
  }

  bool get _displaced => _offset.value > 0;

  /// Moves the sheet by [dy] (down is positive). Returns the part of an
  /// upward move left over once the sheet is fully open, for the list.
  double _dragBy(double dy) {
    if (_closing) return 0;
    _offset.stop();
    final next = _offset.value + dy;
    _offset.value = math.max(0, next);
    return math.min(0, next);
  }

  /// The finger lifted, moving down at [downSpeed] px/s (up is negative).
  void _release(double downSpeed) {
    if (_closing) return;
    final h = _height;
    if (downSpeed > SpringSheet.flingSpeed ||
        _offset.value > h * SpringSheet.closeFraction) {
      _close();
      return;
    }
    _backToOpen(downSpeed);
  }

  /// An upward fling only speeds the return; the clamp keeps it from passing
  /// the top.
  void _backToOpen(double downSpeed) {
    // A critically damped spring only nears 0, so it lands there exactly
    // when done (a new drag cancels it, and then this never runs).
    _offset
        .animateWith(SpringSimulation(
          SpringSheet.spring,
          _offset.value,
          0,
          downSpeed,
        ))
        .then((_) {
      if (mounted && !_closing) _offset.value = 0;
    });
  }

  void _close() {
    // Something in the sheet asks first (a PopScope: words not saved yet). The
    // sheet stays open behind the question.
    if (widget.onClose == null &&
        ModalRoute.of(context)?.popDisposition == RoutePopDisposition.doNotPop) {
      _backToOpen(0);
      Navigator.of(context).maybePop();
      return;
    }
    _closing = true;
    _offset.stop();
    final close = widget.onClose;
    if (close != null) {
      close();
    } else {
      // The route's own exit slides the sheet on down from where it is.
      Navigator.of(context).pop();
    }
  }

  void _closeUnlessClosing() {
    if (!_closing) _close();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final media = MediaQuery.of(context);
    final screen = media.size.height;
    final factor = widget.heightFactor;
    final body = Column(
      key: _body,
      mainAxisSize: factor == null ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The handle: a wide strip so it is easy to catch, the grabber a
        // short two-pass pencil line (R9-10). A screen reader, Voice Control
        // and Switch Control can't drag: for them it is a Close button.
        Semantics(
          container: true,
          button: true,
          label: 'Close',
          onTap: _closeUnlessClosing,
          onDismiss: _closeUnlessClosing,
          child: SizedBox(
            height: 28,
            child: Center(
              child: SizedBox(
                key: const Key('spring-sheet-handle'),
                width: 36,
                height: 8,
                child: CustomPaint(
                  painter: PencilRulePainter(
                    seed: 'grabber',
                    color: Theme.of(context).bottomSheetTheme.dragHandleColor ??
                        t.inkMuted,
                    at: PencilRuleAt.middle,
                    width: 2.4,
                    amp: 0.5,
                  ),
                ),
              ),
            ),
          ),
        ),
        Flexible(
          fit: factor == null ? FlexFit.loose : FlexFit.tight,
          // A sheet body whose list names no controller picks this one up
          // (on phones), so older sheets drag from their list unchanged.
          child: PrimaryScrollController(
            controller: _scroll,
            child: Builder(
              builder: (context) => widget.builder(context, _scroll),
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: screen * (factor ?? SpringSheet.maxFactor),
          minHeight: factor == null ? 0 : screen * factor,
        ),
        child: AnimatedBuilder(
          animation: _offset,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, _offset.value),
            child: child,
          ),
          // Anywhere outside the list drags the sheet; the list keeps its own
          // drags and hands the sheet only a pull down from its top.
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            // Or a screen reader's "scroll down" would drag the sheet shut.
            excludeFromSemantics: true,
            onVerticalDragUpdate: (d) => _dragBy(d.primaryDelta ?? 0),
            onVerticalDragEnd: (d) => _release(d.primaryVelocity ?? 0),
            onVerticalDragCancel: () => _release(0),
            // A pencil loop over the top edge (R9-10); it runs on below the
            // sheet, so only the top and the sides show.
            child: CustomPaint(
              foregroundPainter: _SheetEdgePainter(context.snout.ink),
              child: NotebookPaper(
                radius: sheetRadius,
                // Rows' ink and tile colours paint on this, above the paper.
                child: Material(type: MaterialType.transparency, child: body),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetScrollController extends ScrollController {
  _SheetScrollController(this.sheet);

  final SpringSheetState sheet;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) =>
      _SheetScrollPosition(
        sheet: sheet,
        physics: physics,
        context: context,
        oldPosition: oldPosition,
      );
}

/// A list inside the sheet: a pull down at its top moves the sheet instead
/// of bouncing the list, and while the sheet is pulled down, pushing up
/// raises the sheet before the list scrolls.
class _SheetScrollPosition extends ScrollPositionWithSingleContext {
  _SheetScrollPosition({
    required this.sheet,
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final SpringSheetState sheet;

  /// This list's drag moved the sheet, so its release settles the sheet.
  bool _movedSheet = false;

  @override
  void applyUserOffset(double delta) {
    // delta > 0: the finger moves down.
    if (sheet._displaced || (delta > 0 && pixels <= minScrollExtent)) {
      _movedSheet = true;
      final rest = sheet._dragBy(delta);
      if (rest != 0) super.applyUserOffset(rest);
      return;
    }
    super.applyUserOffset(delta);
  }

  @override
  void goBallistic(double velocity) {
    // velocity > 0: the list was flung up (the finger moved up).
    final moved = _movedSheet;
    _movedSheet = false;
    if (moved && sheet._displaced) {
      sheet._release(-velocity);
      super.goBallistic(0);
      return;
    }
    super.goBallistic(velocity);
  }
}

class _SheetEdgePainter extends CustomPainter {
  const _SheetEdgePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    Pencil.strokeLoop(
      canvas,
      Rect.fromLTWH(1, 1, size.width - 2, size.height + 40),
      radius: sheetRadius,
      seed: 'sheet',
      color: color,
      width: 1.5,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SheetEdgePainter old) => old.color != color;
}
