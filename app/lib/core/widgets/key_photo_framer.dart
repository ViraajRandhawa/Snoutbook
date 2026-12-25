import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../images/key_frame.dart';
import '../theme/snout_tokens.dart';
import 'heading.dart';
import 'spring_sheet.dart';

/// A photo shown through its [KeyFrame]: the frame fills the box (cover), so
/// a square tile shows the middle of the frame. With no frame, or bytes that
/// aren't a JPEG this can measure, it is a plain cover-fit photo.
class FramedPhoto extends StatelessWidget {
  const FramedPhoto({required this.bytes, this.frame, super.key});

  final Uint8List bytes;
  final KeyFrame? frame;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final size = f == null ? null : jpegSize(bytes);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (f == null || size == null) {
      // Decoded at the size it is drawn (spec G13), not the camera's.
      return LayoutBuilder(
        builder: (context, box) => Image.memory(bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: box.maxWidth.isFinite && box.maxWidth > 0
                ? (box.maxWidth * dpr).round()
                : null),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final bw = box.maxWidth, bh = box.maxHeight;
      final s = math.max(bw / (f.w * size.width), bh / (f.h * size.height));
      final iw = size.width * s, ih = size.height * s;
      return ClipRect(
        child: Stack(
          children: [
            Positioned(
              left: -f.x * iw + (bw - f.w * iw) / 2,
              top: -f.y * ih + (bh - f.h * ih) / 2,
              width: iw,
              height: ih,
              child: Image.memory(bytes,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  cacheWidth: iw.isFinite && iw > 0
                      ? math.min(size.width, (iw * dpr).round())
                      : null),
            ),
          ],
        ),
      );
    });
  }
}

/// Opens the framer for [bytes] and returns the chosen frame, or null if the
/// person backed out. [initial] is where the frame starts; [fallback] is what
/// "Reset" goes back to (the frame centred on the dog).
Future<KeyFrame?> showKeyPhotoFramer(
  BuildContext context, {
  required Uint8List bytes,
  required KeyFrame initial,
  required KeyFrame fallback,
  String title = 'Frame the photo',
}) {
  return showSpringSheet<KeyFrame>(
    context: context,
    // The sheet drags from its handle and text; the photo keeps its own
    // drags ([KeyPhotoFramer] claims them first).
    builder: (context, scroll) => _FramerSheet(
        bytes: bytes, initial: initial, fallback: fallback, title: title),
  );
}

class _FramerSheet extends StatefulWidget {
  const _FramerSheet({
    required this.bytes,
    required this.initial,
    required this.fallback,
    required this.title,
  });

  final Uint8List bytes;
  final KeyFrame initial;
  final KeyFrame fallback;
  final String title;

  @override
  State<_FramerSheet> createState() => _FramerSheetState();
}

class _FramerSheetState extends State<_FramerSheet> {
  late KeyFrame _frame = widget.initial;
  var _generation = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: ReadApart(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(Text(widget.title, style: theme.textTheme.titleLarge)),
          const SizedBox(height: 4),
          Text(
            'The bright box is what the profile shows.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: context.snout.inkMuted),
          ),
          const SizedBox(height: 12),
          Center(
            child: KeyPhotoFramer(
              key: ValueKey(_generation),
              bytes: widget.bytes,
              initial: _frame,
              onChanged: (f) => _frame = f,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() {
                    _frame = widget.fallback;
                    _generation++;
                  }),
                  child: const Text('Reset'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(_frame),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ],
      )),
    );
  }
}

/// Pan and pinch a photo under a fixed window of the profile's aspect (4:3 for
/// a landscape photo, 3:4 for a portrait one, [KeyFrame.aspectFor]): the
/// window is exactly what the profile shows, and the rest of the photo stays
/// visible around it, dimmed, so the person sees what gets cut off. The photo
/// always covers the window; [onChanged] reports the frame whenever it moves.
class KeyPhotoFramer extends StatefulWidget {
  const KeyPhotoFramer({
    required this.bytes,
    required this.initial,
    required this.onChanged,
    super.key,
  });

  final Uint8List bytes;
  final KeyFrame initial;
  final ValueChanged<KeyFrame> onChanged;

  static const double maxZoom = 4;

  /// The dimmed margin left and right of the window, and above and below it.
  static const double sideMargin = 24;
  static const double endMargin = 40;

  @override
  State<KeyPhotoFramer> createState() => _KeyPhotoFramerState();
}

class _KeyPhotoFramerState extends State<KeyPhotoFramer> {
  ({int width, int height})? _photo;
  Size _stage = Size.zero;
  Rect _window = Rect.zero;

  /// The photo's scale at zoom 1, where it just covers the window.
  double _cover = 1;
  double _zoom = 1;

  /// The photo's top-left corner, in stage coordinates.
  Offset _offset = Offset.zero;

  double _startZoom = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  Size get _shown => Size(
      _photo!.width * _cover * _zoom, _photo!.height * _cover * _zoom);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final photo = _photo ??= jpegSize(widget.bytes);
    if (photo == null) return;
    final screen = MediaQuery.sizeOf(context);
    final aspect = KeyFrame.aspectFor(photo.width, photo.height);
    final stageW = math.min(screen.width - 32, 480.0);
    var w = stageW - 2 * KeyPhotoFramer.sideMargin;
    var h = w / aspect;
    // The whole stage, margins included, takes at most half the screen, so
    // the sheet's title and buttons fit even on a small phone.
    final maxH = screen.height * 0.5 - 2 * KeyPhotoFramer.endMargin;
    if (h > maxH) {
      h = maxH;
      w = h * aspect;
    }
    final stage = Size(stageW, h + 2 * KeyPhotoFramer.endMargin);
    if (stage == _stage) return;
    _stage = stage;
    _window = Rect.fromLTWH(
        (stageW - w) / 2, KeyPhotoFramer.endMargin, w, h);
    _cover = math.max(w / photo.width, h / photo.height);
    _place(widget.initial);
  }

  void _place(KeyFrame f) {
    final photo = _photo!;
    _zoom = (_window.width / (f.w * photo.width * _cover))
        .clamp(1.0, KeyPhotoFramer.maxZoom);
    final shown = _shown;
    _offset = _clamp(Offset(_window.left - f.x * shown.width,
        _window.top - f.y * shown.height));
  }

  /// Keeps the photo over the whole window. When the photo exactly fills
  /// the window one way, rounding can put the low bound a hair above the
  /// high one; the photo then sits flush with the window that way.
  Offset _clamp(Offset o) {
    final shown = _shown;
    double fit(double v, double lo, double hi) =>
        lo >= hi ? hi : v.clamp(lo, hi).toDouble();
    return Offset(
      fit(o.dx, _window.right - shown.width, _window.left),
      fit(o.dy, _window.bottom - shown.height, _window.top),
    );
  }

  KeyFrame _frame() {
    final shown = _shown;
    final w = (_window.width / shown.width).clamp(0.0, 1.0);
    final h = (_window.height / shown.height).clamp(0.0, 1.0);
    return KeyFrame(
      x: ((_window.left - _offset.dx) / shown.width).clamp(0.0, 1 - w),
      y: ((_window.top - _offset.dy) / shown.height).clamp(0.0, 1 - h),
      w: w,
      h: h,
    );
  }

  void _onStart(ScaleStartDetails d) {
    _startZoom = _zoom;
    _startOffset = _offset;
    _startFocal = d.localFocalPoint;
  }

  void _onUpdate(ScaleUpdateDetails d) {
    // The photo point under the fingers stays under them while zooming.
    final zoom =
        (_startZoom * d.scale).clamp(1.0, KeyPhotoFramer.maxZoom).toDouble();
    final anchor = (_startFocal - _startOffset) / _startZoom;
    setState(() {
      _zoom = zoom;
      _offset = _clamp(d.localFocalPoint - anchor * zoom);
    });
    widget.onChanged(_frame());
  }

  @override
  Widget build(BuildContext context) {
    if (_photo == null) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    final shown = _shown;
    return Semantics(
      label: 'Photo frame',
      hint: 'Drag to move the photo, pinch to zoom',
      image: true,
      // Claims a touch at once, so a drag on the photo moves the photo and
      // never the sheet it sits in.
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          _EagerScaleRecognizer:
              GestureRecognizerFactoryWithHandlers<_EagerScaleRecognizer>(
            _EagerScaleRecognizer.new,
            (r) => r
              ..onStart = _onStart
              ..onUpdate = _onUpdate,
          ),
        },
        child: SizedBox.fromSize(
          size: _stage,
          child: ClipRect(
            child: Stack(
              children: [
                Positioned(
                  left: _offset.dx,
                  top: _offset.dy,
                  width: shown.width,
                  height: shown.height,
                  // Decoded once at twice the fitted width (capped at the
                  // photo's own), so a pinch neither re-decodes nor blurs.
                  child: Image.memory(widget.bytes,
                      fit: BoxFit.fill,
                      gaplessPlayback: true,
                      cacheWidth: math.min(
                          _photo!.width,
                          (_photo!.width *
                                  _cover *
                                  2 *
                                  MediaQuery.devicePixelRatioOf(context))
                              .round())),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _WindowPainter(
                        window: _window,
                        // The night page's paper, so the cut-off part reads
                        // as dimmed on either theme.
                        dim: SnoutTokens.dark.paper.withValues(alpha: 0.7),
                        edge: t.mount,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dims everything outside [window] and draws its edge.
class _WindowPainter extends CustomPainter {
  _WindowPainter({required this.window, required this.dim, required this.edge});

  final Rect window;
  final Color dim;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(window);
    canvas.drawPath(outside, Paint()..color = dim);
    canvas.drawRect(
      window.deflate(1),
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_WindowPainter old) =>
      old.window != window || old.dim != dim || old.edge != edge;
}

/// A scale recognizer that wins its touch as soon as it lands, before any
/// drag around it (the sheet's) can take it.
class _EagerScaleRecognizer extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
