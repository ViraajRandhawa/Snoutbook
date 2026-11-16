import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../images/key_frame.dart';
import '../theme/snout_tokens.dart';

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
    if (f == null || size == null) {
      return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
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
                  fit: BoxFit.fill, gaplessPlayback: true),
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
}) {
  return showModalBottomSheet<KeyFrame>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) =>
        _FramerSheet(bytes: bytes, initial: initial, fallback: fallback),
  );
}

class _FramerSheet extends StatefulWidget {
  const _FramerSheet(
      {required this.bytes, required this.initial, required this.fallback});

  final Uint8List bytes;
  final KeyFrame initial;
  final KeyFrame fallback;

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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Frame the key photo', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'This is the picture people see first. Drag to move it, pinch to '
            'zoom.',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: context.snout.inkMuted),
          ),
          const SizedBox(height: 16),
          Center(
            child: KeyPhotoFramer(
              key: ValueKey(_generation),
              bytes: widget.bytes,
              initial: _frame,
              onChanged: (f) => _frame = f,
            ),
          ),
          const SizedBox(height: 16),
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
      ),
    );
  }
}

/// Pan and pinch a photo inside a fixed frame of the key-photo aspect (4:3 for
/// a landscape photo, 3:4 for a portrait one). The photo always covers the
/// frame; [onChanged] reports the frame whenever it moves.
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

  @override
  State<KeyPhotoFramer> createState() => _KeyPhotoFramerState();
}

class _KeyPhotoFramerState extends State<KeyPhotoFramer> {
  final _controller = TransformationController();
  ({int width, int height})? _photo;
  Size _viewport = Size.zero;
  Size _child = Size.zero;

  @override
  void initState() {
    super.initState();
    // Every change, fling included, so the frame is where the photo stopped.
    _controller.addListener(() {
      if (_viewport != Size.zero) widget.onChanged(_frame());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final photo = _photo ??= jpegSize(widget.bytes);
    if (photo == null) return;
    final screen = MediaQuery.sizeOf(context);
    final aspect = KeyFrame.aspectFor(photo.width, photo.height);
    var w = math.min(screen.width - 32, 480.0);
    var h = w / aspect;
    final maxH = screen.height * 0.55;
    if (h > maxH) {
      h = maxH;
      w = h * aspect;
    }
    final viewport = Size(w, h);
    if (viewport == _viewport) return;
    _viewport = viewport;
    // The photo at scale 1 just covers the frame.
    final cover = math.max(w / photo.width, h / photo.height);
    _child = Size(photo.width * cover, photo.height * cover);
    _controller.value = _matrixFor(widget.initial);
  }

  Matrix4 _matrixFor(KeyFrame f) {
    final s = (_viewport.width / (f.w * _child.width))
        .clamp(1.0, KeyPhotoFramer.maxZoom);
    final double tx = -(f.x * _child.width * s)
        .clamp(0.0, math.max(0.0, _child.width * s - _viewport.width))
        .toDouble();
    final double ty = -(f.y * _child.height * s)
        .clamp(0.0, math.max(0.0, _child.height * s - _viewport.height))
        .toDouble();
    // Column-major: a uniform scale with the translation in the last column.
    return Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  KeyFrame _frame() {
    final m = _controller.value.storage;
    final s = m[0];
    final w = (_viewport.width / s / _child.width).clamp(0.0, 1.0);
    final h = (_viewport.height / s / _child.height).clamp(0.0, 1.0);
    return KeyFrame(
      x: (-m[12] / s / _child.width).clamp(0.0, 1 - w),
      y: (-m[13] / s / _child.height).clamp(0.0, 1 - h),
      w: w,
      h: h,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_photo == null) {
      return const SizedBox.shrink();
    }
    final t = context.snout;
    return Semantics(
      label: 'Key photo frame',
      hint: 'Drag to move the photo, pinch to zoom',
      image: true,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: t.ink, width: 1.5),
          borderRadius: BorderRadius.circular(2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox.fromSize(
            size: _viewport,
            child: InteractiveViewer(
              transformationController: _controller,
              constrained: false,
              minScale: 1,
              maxScale: KeyPhotoFramer.maxZoom,
              boundaryMargin: EdgeInsets.zero,
              child: SizedBox.fromSize(
                size: _child,
                child: Image.memory(widget.bytes,
                    fit: BoxFit.fill, gaplessPlayback: true),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
