import 'dart:async';
import 'dart:math' as math;

import 'package:app_settings/app_settings.dart';
import 'package:camera/camera.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/shell/presentation/main_shell.dart' show ShellTab;
import '../icons/phosphor_icons.dart';
import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/snout_tokens.dart';
import 'camera_session.dart';
import 'camera_shot.dart';
import 'camera_zoom.dart';
import 'dog_library.dart';

/// "Discard this dog?" [Discard] [Keep adding]: true to discard.
Future<bool> confirmDiscardDog(BuildContext context) async {
  final discard = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: const Text(CameraWords.discardTitle),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(CameraWords.keepAdding),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(context, true),
          child: const Text(CameraWords.discard),
        ),
      ],
    ),
  );
  return discard ?? false;
}

/// Which job the camera is doing.
enum CameraMode {
  /// One photo, handed to [SnoutCamera.onCaptured] at the shutter.
  scan,

  /// Up to [kMaxDogPhotos] photos in a filmstrip, handed out on Next.
  add,
}

/// The spec 3.1 words, in one place.
abstract final class CameraWords {
  static const dogInFrame = 'Dog in frame';
  static const noDogYet = 'No dog yet';
  static const next = 'Next';
  static const needsCamera = 'Snoutbook needs the camera to see the dog.';
  static const openSettings = 'Open Settings';
  static const choosePhoto = 'Choose a photo';
  static const discardTitle = 'Discard this dog?';
  static const discard = 'Discard';
  static const keepAdding = 'Keep adding';
}

/// A second tap this soon after the first, near it, is a double tap (1x ⇄ 2x).
const Duration kDoubleTapGap = Duration(milliseconds: 300);

/// The one camera (spec 3.1, R3), used by Scan and Add Dog: a full-bleed
/// preview with only camera chrome. Pinch zooms continuously (switching to the
/// ultra-wide below 1x where there is one), tap focuses, double tap toggles 2x,
/// the live chip says whether a dog is in frame (iOS, Apple Vision).
class SnoutCamera extends ConsumerStatefulWidget {
  const SnoutCamera({
    required this.mode,
    this.initial = const [],
    this.onCaptured,
    this.onPickGallery,
    this.onNext,
    this.onCancel,
    this.onChanged,
    this.confirmDiscard = true,
    super.key,
  });

  final CameraMode mode;

  /// Add mode: photos already in the strip.
  final List<CameraShot> initial;

  /// Scan mode: the shutter's photo.
  final ValueChanged<CameraShot>? onCaptured;

  /// Scan mode: the gallery thumbnail was tapped (the caller picks one photo).
  final VoidCallback? onPickGallery;

  /// Add mode: Next, with the strip in display order (`[0]` = KEY).
  final ValueChanged<List<CameraShot>>? onNext;

  /// Add mode: X.
  final VoidCallback? onCancel;

  /// Add mode: after every add, remove or re-order.
  final ValueChanged<List<CameraShot>>? onChanged;

  /// Add mode: ask "Discard this dog?" when X would lose photos it was not
  /// given.
  final bool confirmDiscard;

  @override
  ConsumerState<SnoutCamera> createState() => _SnoutCameraState();
}

class _SnoutCameraState extends ConsumerState<SnoutCamera>
    with WidgetsBindingObserver, CameraGateBinding<SnoutCamera>, TickerProviderStateMixin {
  @override
  final CameraSession session = CameraSession();

  @override
  int? get shellTab => widget.mode == CameraMode.scan ? ShellTab.scan : ShellTab.addDog;

  bool get _add => widget.mode == CameraMode.add;

  late List<CameraShot> _shots = List.of(widget.initial);
  bool _capturing = false;
  bool _picking = false;
  Uint8List? _galleryThumb;

  // Tap focus: where, and a fresh key per tap so the square springs again.
  Offset? _focusAt;
  int _focusTaps = 0;
  DateTime? _lastTap;
  Offset? _lastTapAt;
  bool _pinching = false;

  late final AnimationController _whiteFlash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 80),
  );

  // Add mode: the photo just taken flies from the preview into its filmstrip
  // slot (spec 3.1). [_flown] are shots that arrived that way, so the strip
  // shows them without its own fly-in.
  late final AnimationController _flight = AnimationController(vsync: this);
  final GlobalKey _bodyKey = GlobalKey();
  /// Shots that arrived by flight, each with a key on its print that stays
  /// put (a key that came and went would rebuild the print and blink it).
  final Map<CameraShot, GlobalKey> _flown = {};
  CameraShot? _flying;
  Rect? _flightTo;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
    unawaited(_loadGalleryThumb());
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    session.dispose();
    _whiteFlash.dispose();
    _flight.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadGalleryThumb() async {
    final thumb = await ref.read(dogLibraryProvider).latestThumb();
    if (mounted && thumb != null) setState(() => _galleryThumb = thumb);
  }

  // ---- Shots ----------------------------------------------------------------

  bool get _full => _shots.length >= kMaxDogPhotos;

  void _setShots(List<CameraShot> shots) {
    setState(() => _shots = shots);
    widget.onChanged?.call(List.unmodifiable(shots));
  }

  bool get _holdsNewPhotos => _shots.any((s) => !widget.initial.contains(s));

  Future<void> _shutter() async {
    if (_capturing || !session.ready) return;
    if (_add && _full) {
      Haptics.warning();
      return;
    }
    setState(() => _capturing = true);
    if (!AppMotion.reduced(context)) {
      unawaited(_whiteFlash.forward(from: 0).then((_) => _whiteFlash.reverse()));
    }
    Haptics.light();
    final shot = await session.capture();
    if (!mounted) return;
    setState(() => _capturing = false);
    if (shot == null) {
      Haptics.error();
      return;
    }
    if (_add) {
      _flyIn(shot);
    } else {
      widget.onCaptured?.call(shot);
    }
  }

  /// Adds [shot] to the strip, flying it there from the full preview; under
  /// Reduce Motion it just appears.
  void _flyIn(CameraShot shot) {
    if (AppMotion.reduced(context)) {
      _setShots([..._shots, shot]);
      return;
    }
    if (_flying != null) _land();
    _flown[shot] = GlobalKey();
    setState(() {
      _flying = shot;
      _flightTo = null;
    });
    _setShots([..._shots, shot]);
    // Where its slot is, once the strip has laid it out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_flying, shot)) return;
      final body = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
      final slot = _flown[shot]?.currentContext?.findRenderObject() as RenderBox?;
      if (body == null || slot == null || !body.hasSize || !slot.hasSize) {
        _land();
        return;
      }
      final topLeft = slot.localToGlobal(Offset.zero, ancestor: body);
      setState(() => _flightTo = topLeft & slot.size);
      _flight
        ..duration = AppSprings.hero.duration
        ..value = 0;
      unawaited(_flight.animateTo(1, curve: AppSprings.hero.curve).whenComplete(() {
        if (identical(_flying, shot)) {
          Haptics.light();
          _land();
        }
      }));
    });
  }

  void _land() {
    if (!mounted) return;
    setState(() {
      _flying = null;
      _flightTo = null;
    });
  }

  Widget _flightLayer() {
    final shot = _flying;
    final to = _flightTo;
    if (shot == null || to == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: _flight,
          builder: (context, _) {
            final rect = Rect.lerp(Offset.zero & box.biggest, to, _flight.value)!;
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4 * _flight.value),
                    child: Image.memory(shot.bytes, fit: BoxFit.cover, gaplessPlayback: true),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _gallery() async {
    if (!_add) {
      widget.onPickGallery?.call();
      return;
    }
    if (_picking) return;
    if (_full) {
      Haptics.warning();
      return;
    }
    _picking = true;
    try {
      await for (final shot in ref.read(dogLibraryProvider).pick(kMaxDogPhotos - _shots.length)) {
        if (!mounted || _full) break;
        _setShots([..._shots, shot]);
      }
    } finally {
      _picking = false;
    }
  }

  Future<void> _shotActions(int index) async {
    Haptics.selection();
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        actions: [
          if (index != 0)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(context, 'key'),
              child: const Text('Make key photo'),
            ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, 'remove'),
            child: const Text('Remove'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (!mounted || index >= _shots.length) return;
    if (action == 'key') _setShots(makeKey(_shots, index));
    if (action == 'remove') _setShots([..._shots]..removeAt(index));
  }

  void _next() {
    if (_shots.length < kMinDogPhotos) return;
    Haptics.light();
    widget.onNext?.call(List.unmodifiable(_shots));
  }

  Future<bool> _mayLeave() async =>
      !widget.confirmDiscard || !_holdsNewPhotos || await confirmDiscardDog(context);

  Future<void> _cancel() async {
    if (await _mayLeave() && mounted) widget.onCancel?.call();
  }

  // ---- Gestures -------------------------------------------------------------

  void _tapUp(TapUpDetails d, Size box) {
    final now = DateTime.now();
    final last = _lastTap, lastAt = _lastTapAt;
    if (last != null &&
        lastAt != null &&
        now.difference(last) < kDoubleTapGap &&
        (d.localPosition - lastAt).distance < 40) {
      _lastTap = null;
      session.toggleZoom();
      Haptics.selection();
      return;
    }
    _lastTap = now;
    _lastTapAt = d.localPosition;
    final controller = session.controller;
    final preview = controller?.value.previewSize;
    if (controller == null || preview == null) return;
    // The plugin reports the sensor's landscape size; on a portrait phone it
    // is drawn turned a quarter.
    final drawn = box.height >= box.width
        ? Size(math.min(preview.width, preview.height), math.max(preview.width, preview.height))
        : Size(math.max(preview.width, preview.height), math.min(preview.width, preview.height));
    unawaited(session.focus(previewPoint(box: box, preview: drawn, tap: d.localPosition)));
    setState(() {
      _focusAt = d.localPosition;
      _focusTaps++;
    });
  }

  // ---- Build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final body = ColoredBox(
      key: _bodyKey,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (session.problem != null)
            _ProblemView(
              problem: session.problem!,
              onChoosePhoto: _gallery,
              onRetry: session.retry,
            )
          else
            _previewLayer(),
          if (_focusAt != null)
            _FocusSquare(key: ValueKey(_focusTaps), at: _focusAt!, color: t.highlighter),
          IgnorePointer(
            child: FadeTransition(
              opacity: _whiteFlash,
              child: const ColoredBox(color: Colors.white),
            ),
          ),
          _topBar(),
          _bottom(),
          _flightLayer(),
        ],
      ),
    );
    // Light status bar icons over the camera.
    final themed = AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: body,
    );
    if (!_add) return themed;
    return PopScope(
      canPop: !widget.confirmDiscard || !_holdsNewPhotos,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _cancel();
      },
      child: Scaffold(backgroundColor: Colors.black, body: themed),
    );
  }

  Widget _previewLayer() {
    final controller = session.controller;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _tapUp(d, size),
        onScaleStart: (d) {
          _pinching = d.pointerCount >= 2;
          if (_pinching) session.pinchStart();
        },
        onScaleUpdate: (d) {
          if (d.pointerCount < 2) return;
          if (!_pinching) {
            _pinching = true;
            session.pinchStart();
          }
          session.pinch(d.scale);
        },
        onScaleEnd: (_) => setState(() => _pinching = false),
        child: controller == null || !controller.value.isInitialized
            ? const SizedBox.expand()
            : CameraCoverPreview(controller: controller),
      );
    });
  }

  Widget _topBar() {
    final dog = session.dogInFrame;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x4D000000), Color(0x00000000)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: SizedBox(
              height: 44,
              child: Row(
                children: [
                  if (_add)
                    _RoundButton(
                      label: 'Cancel',
                      onPressed: _cancel,
                      child: Icon(PhosphorIcons.x(), size: 20, color: context.snout.camInk),
                    )
                  else
                    const SizedBox(width: 44),
                  Expanded(
                    child: Center(
                      child: dog == null || session.problem != null
                          ? const SizedBox.shrink()
                          : LiveDogChip(dogInFrame: dog),
                    ),
                  ),
                  if (session.problem == null)
                    _RoundButton(
                      label: 'Flash ${session.flash.name}',
                      onPressed: () {
                        Haptics.selection();
                        unawaited(session.cycleFlash());
                      },
                      child: FlashGlyph(mode: session.flash, color: context.snout.camInk, lit: context.snout.highlighter),
                    )
                  else
                    const SizedBox(width: 44),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottom() {
    final zoom = session.zoom;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (zoom != null && session.problem == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: ZoomPills(
                    zoom: zoom,
                    pinching: _pinching,
                    onSelect: (p) {
                      Haptics.selection();
                      session.selectZoom(p);
                    },
                  ),
                ),
              if (_add)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: SizedBox(
                    height: 72,
                    child: Filmstrip(
                      shots: _shots,
                      onTap: _shotActions,
                      flown: _flown,
                      landing: _flying,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GalleryThumb(thumb: _galleryThumb, onTap: _gallery),
                    if (session.problem == null)
                      Shutter(
                        enabled: session.ready && !_capturing && !(_add && _full),
                        onPressed: _shutter,
                      )
                    else
                      const SizedBox(width: 72, height: 72),
                    if (_add)
                      NextPill(count: _shots.length, onPressed: _shots.length >= kMinDogPhotos ? _next : null)
                    else
                      const SizedBox(width: 44),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The preview filling its box (BoxFit.cover), centred.
class CameraCoverPreview extends StatelessWidget {
  const CameraCoverPreview({super.key, required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final preview = controller.value.previewSize;
    if (preview == null) return CameraPreview(controller);
    return LayoutBuilder(builder: (context, box) {
      final portrait = box.maxHeight >= box.maxWidth;
      final long = math.max(preview.width, preview.height);
      final short = math.min(preview.width, preview.height);
      return ClipRect(
        child: OverflowBox(
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: portrait ? short : long,
              height: portrait ? long : short,
              child: CameraPreview(controller),
            ),
          ),
        ),
      );
    });
  }
}

/// "Dog in frame" (mint dot) or "No dog yet" (grey dot): the words cross-fade
/// in 150 ms and the pill's width springs between them.
class LiveDogChip extends StatelessWidget {
  const LiveDogChip({required this.dogInFrame, this.compact = false, super.key});

  final bool dogInFrame;

  /// The album's live tile: smaller, and "Dog" only when there is one.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = compact ? 'Dog' : (dogInFrame ? CameraWords.dogInFrame : CameraWords.noDogYet);
    final dot = compact ? 7.0 : 9.0;
    return Semantics(
      liveRegion: true,
      label: text,
      child: ExcludeSemantics(
        child: AnimatedSize(
          duration: AppMotion.durationOf(context, AppSprings.quick),
          curve: AppMotion.curveOf(context, AppSprings.quick),
          child: Container(
            height: compact ? 24 : 34,
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 14),
            decoration: BoxDecoration(
              color: const Color(0x9E0A0C10),
              borderRadius: BorderRadius.circular(compact ? 12 : 17),
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              child: Row(
                key: ValueKey(dogInFrame),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dogInFrame ? t.mint : const Color(0xFF8A90A0),
                    ),
                  ),
                  SizedBox(width: compact ? 5 : 8),
                  Text(
                    text,
                    style: TextStyle(
                      color: t.camInk,
                      fontSize: compact ? 11 : 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `.5  1×  2  3`: the lit pill is yellow and shows the live value while
/// pinching ("1.7×").
class ZoomPills extends StatelessWidget {
  const ZoomPills({required this.zoom, required this.onSelect, this.pinching = false, super.key});

  final CameraZoom zoom;
  final ValueChanged<double> onSelect;
  final bool pinching;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final mono = Theme.of(context).textTheme.labelMedium ?? const TextStyle();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final p in zoom.presets)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Semantics(
              button: true,
              selected: zoom.isLit(p),
              label: 'Zoom ${CameraZoom.presetLabel(p)}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(p),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: AnimatedContainer(
                      duration: AppMotion.durationOf(context, AppSprings.quick),
                      curve: AppMotion.curveOf(context, AppSprings.quick),
                      width: zoom.isLit(p) ? 44 : 38,
                      height: zoom.isLit(p) ? 44 : 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: zoom.isLit(p) ? const Color(0xBF0A0C10) : const Color(0x990A0C10),
                      ),
                      child: Text(
                        zoom.isLit(p) ? zoom.label : CameraZoom.presetLabel(p),
                        style: mono.copyWith(
                          fontSize: 13,
                          letterSpacing: 0,
                          color: zoom.isLit(p) ? t.highlighter : t.camInk,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The flash glyph only (spec 3.1): a bolt, struck through when off, with a
/// small A when auto, yellow when on.
class FlashGlyph extends StatelessWidget {
  const FlashGlyph({required this.mode, required this.color, required this.lit, super.key});

  final FlashMode mode;
  final Color color;
  final Color lit;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(22, 22),
        painter: _FlashPainter(mode, color, lit),
      );
}

class _FlashPainter extends CustomPainter {
  _FlashPainter(this.mode, this.color, this.lit);

  final FlashMode mode;
  final Color color;
  final Color lit;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    // The mockup's bolt: M13 2 4 14h7l-1 8 9-12h-7z
    final bolt = Path()
      ..moveTo(13 * s, 2 * s)
      ..lineTo(4 * s, 14 * s)
      ..lineTo(11 * s, 14 * s)
      ..lineTo(10 * s, 22 * s)
      ..lineTo(19 * s, 10 * s)
      ..lineTo(12 * s, 10 * s)
      ..close();
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * s
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    if (mode == FlashMode.always) {
      canvas.drawPath(bolt, Paint()..color = lit);
      return;
    }
    canvas.drawPath(bolt, stroke);
    if (mode == FlashMode.off) {
      canvas.drawLine(Offset(3 * s, 3 * s), Offset(21 * s, 21 * s), stroke);
    } else {
      final tp = TextPainter(
        text: TextSpan(
          text: 'A',
          style: TextStyle(color: color, fontSize: 9 * s, fontWeight: FontWeight.w700),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(19 * s, 15 * s));
    }
  }

  @override
  bool shouldRepaint(_FlashPainter old) =>
      old.mode != mode || old.color != color || old.lit != lit;
}

/// A 44 pt round control on the preview.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.label, required this.onPressed, required this.child});

  final String label;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x59000000)),
            child: ExcludeSemantics(child: child),
          ),
        ),
      );
}

/// 72 pt shutter with a cream ring; the disc scales to 0.92 on press (snappy).
class Shutter extends StatefulWidget {
  const Shutter({required this.enabled, required this.onPressed, this.size = 72, super.key});

  final bool enabled;
  final VoidCallback onPressed;
  final double size;

  @override
  State<Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<Shutter> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final ink = context.snout.camInk;
    final ring = widget.size * 5 / 76;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: 'Take photo',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: widget.enabled
            ? (_) {
                setState(() => _down = false);
                widget.onPressed();
              }
            : null,
        child: Opacity(
          opacity: widget.enabled ? 1 : 0.5,
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: ring)),
            alignment: Alignment.center,
            child: AnimatedScale(
              scale: _down ? 0.92 : 1,
              duration: AppMotion.durationOf(context, AppSprings.snappy),
              curve: AppMotion.curveOf(context, AppSprings.snappy),
              child: Container(
                width: widget.size - ring * 2 - 6,
                height: widget.size - ring * 2 - 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The 44 pt gallery button: the newest library photo, radius 8.
class GalleryThumb extends StatelessWidget {
  const GalleryThumb({required this.thumb, required this.onTap, super.key});

  final Uint8List? thumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: CameraWords.choosePhoto,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: const Color(0x590A0C10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: t.camInk, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: thumb == null
              ? Icon(PhosphorIcons.images(), size: 20, color: t.camInk)
              : Image.memory(
                  thumb!,
                  fit: BoxFit.cover,
                  cacheWidth: (44 * dpr).round(),
                  gaplessPlayback: true,
                ),
        ),
      ),
    );
  }
}

/// The yellow Next pill with a count badge; dimmed below [kMinDogPhotos].
class NextPill extends StatelessWidget {
  const NextPill({required this.count, required this.onPressed, super.key});

  final int count;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${CameraWords.next}, $count photos',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: AnimatedOpacity(
          opacity: enabled ? 1 : 0.4,
          duration: const Duration(milliseconds: 150),
          child: ExcludeSemantics(
            child: Container(
              height: 44,
              padding: const EdgeInsets.only(left: 16, right: 11),
              decoration: BoxDecoration(color: t.highlighter, borderRadius: BorderRadius.circular(22)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    CameraWords.next,
                    style: TextStyle(color: t.onHighlighter, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 7),
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: t.onHighlighter, shape: BoxShape.circle),
                    child: Text(
                      '$count',
                      style: (Theme.of(context).textTheme.labelMedium ?? const TextStyle())
                          .copyWith(color: t.highlighter, fontSize: 12, letterSpacing: 0),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Add mode's photos: 56 pt taped prints, newest at the right, KEY under the
/// first. A new one rises in (hero spring) and lands with a light tap; one
/// that flew here from the preview (a key in [flown], put on its print) is
/// just shown, and stays hidden while it is [landing] so the flying copy takes
/// its place.
class Filmstrip extends StatelessWidget {
  const Filmstrip({
    required this.shots,
    required this.onTap,
    this.flown = const {},
    this.landing,
    super.key,
  });

  final List<CameraShot> shots;
  final ValueChanged<int> onTap;
  final Map<CameraShot, GlobalKey> flown;
  final CameraShot? landing;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Row(
        children: [
          for (var i = 0; i < shots.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _FlyIn(
                key: ObjectKey(shots[i]),
                animate: !flown.containsKey(shots[i]),
                child: Opacity(
                  key: flown[shots[i]],
                  opacity: identical(shots[i], landing) ? 0 : 1,
                  child: _Print(
                    shot: shots[i],
                    isKey: i == 0,
                    tilt: i.isEven ? -2 : 2,
                    index: i,
                    onTap: () => onTap(i),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FlyIn extends StatefulWidget {
  const _FlyIn({required this.child, this.animate = true, super.key});

  final Widget child;
  final bool animate;

  @override
  State<_FlyIn> createState() => _FlyInState();
}

class _FlyInState extends State<_FlyIn> {
  bool _landed = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) return widget.child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.durationOf(context, AppSprings.hero),
      curve: AppMotion.curveOf(context, AppSprings.hero),
      onEnd: () {
        if (_landed) return;
        _landed = true;
        Haptics.light();
      },
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 90),
          child: Transform.scale(scale: 0.4 + 0.6 * v, child: child),
        ),
      ),
      child: widget.child,
    );
  }
}

class _Print extends StatelessWidget {
  const _Print({
    required this.shot,
    required this.isKey,
    required this.tilt,
    required this.index,
    required this.onTap,
  });

  final CameraShot shot;
  final bool isKey;
  final double tilt;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: isKey ? 'Key photo' : 'Photo ${index + 1}',
      child: GestureDetector(
        onTap: onTap,
        child: Transform.rotate(
          angle: tilt * math.pi / 180,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: t.mount,
                  boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 2))],
                ),
                child: Image.memory(
                  shot.bytes,
                  fit: BoxFit.cover,
                  cacheWidth: (50 * dpr).round(),
                  gaplessPlayback: true,
                ),
              ),
              if (isKey)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: -6,
                  child: Center(
                    child: Transform.rotate(
                      angle: -3 * math.pi / 180,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        color: t.highlighter,
                        child: Text(
                          'KEY',
                          style: (Theme.of(context).textTheme.labelSmall ?? const TextStyle()).copyWith(
                            color: t.onHighlighter,
                            fontSize: 9,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tap focus: a yellow square that springs from 1.2 to 1.0 and fades after 1 s.
class _FocusSquare extends StatelessWidget {
  const _FocusSquare({required this.at, required this.color, super.key});

  final Offset at;
  final Color color;

  static const double size = 76;

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return Positioned(
      left: at.dx - size / 2,
      top: at.dy - size / 2,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1300),
          builder: (context, v, child) {
            final ms = v * 1300;
            final spring = reduced ? 1.0 : AppSprings.snappy.curve.transform((ms / AppSprings.snappy.duration.inMilliseconds).clamp(0.0, 1.0));
            final scale = 1.2 - 0.2 * spring;
            final opacity = ms < 1000 ? 1.0 : (1 - (ms - 1000) / 300).clamp(0.0, 1.0);
            return Opacity(opacity: opacity, child: Transform.scale(scale: scale, child: child));
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(border: Border.all(color: color, width: 1.5)),
          ),
        ),
      ),
    );
  }
}

/// No preview: denied, no camera, or it wouldn't start (spec 3.1 words).
class _ProblemView extends StatelessWidget {
  const _ProblemView({required this.problem, required this.onChoosePhoto, required this.onRetry});

  final CameraProblem problem;
  final VoidCallback onChoosePhoto;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final denied = problem == CameraProblem.denied;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(PhosphorIcons.camera(), size: 40, color: t.camInk.withValues(alpha: 0.7)),
              const SizedBox(height: 16),
              if (denied)
                Text(
                  CameraWords.needsCamera,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.camInk, fontSize: 17, height: 1.35),
                ),
              const SizedBox(height: 20),
              if (denied)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: t.highlighter,
                    foregroundColor: t.onHighlighter,
                    minimumSize: const Size(200, 48),
                  ),
                  onPressed: () => unawaited(AppSettings.openAppSettings()),
                  child: const Text(CameraWords.openSettings),
                ),
              if (problem == CameraProblem.failed)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: t.camInk),
                  onPressed: onRetry,
                  child: const Text('Try again'),
                ),
              const SizedBox(height: 8),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: t.camInk, minimumSize: const Size(200, 48)),
                onPressed: onChoosePhoto,
                child: const Text(CameraWords.choosePhoto),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
