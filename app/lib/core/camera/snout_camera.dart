import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_settings/app_settings.dart';
import 'package:camera/camera.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/shell/presentation/main_shell.dart' show ShellTab;
import '../icons/phosphor_icons.dart';
import '../images/pick_failed.dart';
import '../images/same_photo.dart';
import '../motion/haptics.dart';
import '../motion/springs.dart';
import '../theme/app_theme.dart';
import '../theme/snout_tokens.dart';
import '../widgets/notebook/pencil.dart';
import 'camera_pencil.dart';
import 'camera_session.dart';
import 'camera_shot.dart';
import 'camera_zoom.dart';
import 'dog_aim.dart';
import 'dog_library.dart';

/// Says why Next does nothing yet: [CameraWords.tooFew].
void showTooFewPhotos(BuildContext context, int count) {
  Haptics.warning();
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        key: const Key('too-few-photos'),
        content: Text(CameraWords.tooFew(count))));
}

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

  /// The live chip for somebody who can't see the picture.
  static String aim(DogAim aim) => switch (aim) {
        DogAim.none => noDogYet,
        DogAim.left => 'Dog on the left',
        DogAim.right => 'Dog on the right',
        DogAim.high => 'Dog near the top',
        DogAim.low => 'Dog near the bottom',
        DogAim.far => 'Dog far away, move closer',
        DogAim.good => dogInFrame,
      };
  static const next = 'Next';
  static const needsCamera = 'Snoutbook needs the camera to see the dog.';
  static const openSettings = 'Open Settings';
  static const choosePhoto = 'Choose a photo';
  static const addPhoto = 'Take another photo';
  static const discardTitle = 'Discard this dog?';
  static const discard = 'Discard';
  static const keepAdding = 'Keep adding';
  static const scan = 'Scan';
  static const newDog = 'New dog';
  static const cancel = 'Cancel';

  /// The camera over the album or Details: leaving keeps its photos.
  static const back = 'Back';

  /// A tap on Next before there are [kMinDogPhotos] photos (12-16: a new
  /// user with one photo saw a dimmed Next, took Cancel and lost the photo,
  /// four drafts running).
  static String tooFew(int count) => count == 0
      ? 'Add two photos of this dog, from different angles.'
      : 'Add one more photo. A second angle helps tell this dog apart.';

  /// The line above the shutter where there is no live chip (Android).
  static const pointAtDog = "POINT AT A DOG'S FACE";
}

/// "NEW ENTRY · 6 DEC 2026": the stamp in the viewfinder's corner (date only).
String newEntryStamp(DateTime d) {
  const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  return 'NEW ENTRY · ${d.day} ${months[d.month - 1]} ${d.year}';
}

/// [bar] with its words at most 20 % larger: side by side in one line, they
/// ran into each other or were cut at the phone's largest text (sb47).
PreferredSizeWidget narrowBar(AppBar bar) => PreferredSize(
      preferredSize: bar.preferredSize,
      child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: kBarTextScale, child: bar),
    );

const double kBarTextScale = 1.2;

/// A second tap this soon after the first, near it, is a double tap (1x ⇄ 2x).
const Duration kDoubleTapGap = Duration(milliseconds: 300);

/// The one camera (spec 3.1, R3), used by Scan and Add Dog. Round 9 (R9-7):
/// the round-7 page is back: grid paper, a titled bar, and the preview framed
/// by the page margin with corner brackets, a centre cross and the NEW ENTRY
/// stamp; round 8's controls sit inside the frame. Pinch zooms continuously (switching to the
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
    this.cancelLabel = CameraWords.cancel,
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

  /// Add mode: the words on X ([CameraWords.back] when leaving keeps the
  /// photos).
  final String cancelLabel;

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
  final GlobalKey _viewfinderKey = GlobalKey();
  final GlobalKey _previewBoundaryKey = GlobalKey();
  ui.Image? _frozenFrame;
  /// Shots that arrived by flight, each with a key on its print that stays
  /// put (a key that came and went would rebuild the print and blink it).
  final Map<CameraShot, GlobalKey> _flown = {};
  CameraShot? _flying;
  Rect? _flightFrom;
  Rect? _flightTo;

  @override
  void initState() {
    super.initState();
    session.onBeforeLensSwitch = _snapshotPreview;
    session.addListener(_changed);
    session.aim.addListener(_onAim);
    unawaited(_loadGalleryThumb());
  }

  @override
  void dispose() {
    session.onBeforeLensSwitch = null;
    session.removeListener(_changed);
    session.aim.removeListener(_onAim);
    _clearFrozenFrame();
    session.dispose();
    _whiteFlash.dispose();
    _flight.dispose();
    super.dispose();
  }

  /// A tick when the dog is well in the picture, for somebody who aims by ear.
  void _onAim() {
    if (session.aim.value == DogAim.good &&
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .accessibleNavigation) {
      Haptics.light();
    }
  }

  void _changed() {
    if (!session.switching && _frozenFrame != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !session.switching && _frozenFrame != null) {
          setState(_clearFrozenFrame);
        }
      });
    }
    if (mounted) setState(() {});
  }

  Future<void> _snapshotPreview() async {
    final boundary = _previewBoundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return;
    try {
      final image = await boundary.toImage(pixelRatio: 0.5);
      if (!mounted) {
        image.dispose();
        return;
      }
      _clearFrozenFrame();
      setState(() => _frozenFrame = image);
    } catch (_) {
      // Best-effort: if the texture can't be snapshotted, fall back to the swap.
    }
  }

  void _clearFrozenFrame() {
    _frozenFrame?.dispose();
    _frozenFrame = null;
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
      // Not only a buzz: say it (L3).
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            key: Key('shutter-failed'),
            content: Text('That photo didn’t take. Try again.')));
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
      final finder = _viewfinderKey.currentContext?.findRenderObject() as RenderBox?;
      if (body == null || slot == null || finder == null || !body.hasSize || !slot.hasSize || !finder.hasSize) {
        _land();
        return;
      }
      // From the viewfinder to its print on the paper below.
      setState(() {
        _flightFrom = finder.localToGlobal(Offset.zero, ancestor: body) & finder.size;
        _flightTo = slot.localToGlobal(Offset.zero, ancestor: body) & slot.size;
      });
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
      _flightFrom = null;
      _flightTo = null;
    });
  }

  Widget _flightLayer() {
    final shot = _flying;
    final from = _flightFrom;
    final to = _flightTo;
    if (shot == null || from == null || to == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: _flight,
          builder: (context, _) {
            final rect = Rect.lerp(from, to, _flight.value)!;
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
    var repeats = 0;
    String? note;
    try {
      await for (final shot in ref.read(dogLibraryProvider).pick(kMaxDogPhotos - _shots.length)) {
        if (!mounted || _full) break;
        if (_shots.any((s) => samePhoto(s.bytes, shot.bytes))) {
          repeats++;
          continue;
        }
        _setShots([..._shots, shot]);
      }
      if (repeats > 0) note = repeatedPhotosText(repeats);
    } on Object catch (e) {
      // Photos turned off for Snoutbook, most likely: say so, not nothing.
      Haptics.warning();
      note = pickFailedText(e);
    } finally {
      _picking = false;
    }
    if (note != null && mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(note)));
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
    // The page: grid paper (main.dart paints it behind every route), the
    // camera inside the page margins, and in add mode the photos taped onto
    // the paper below it.
    final page = Stack(
      key: _bodyKey,
      fit: StackFit.expand,
      children: [
        Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(AppSpace.l, AppSpace.s, AppSpace.l, _add ? AppSpace.m : AppSpace.l),
                child: _viewfinder(),
              ),
            ),
            if (_add)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.m),
                child: Filmstrip(
                  shots: _shots,
                  onTap: _shotActions,
                  flown: _flown,
                  landing: _flying,
                  onAdd: _full ? null : () => unawaited(_shutter()),
                ),
              ),
          ],
        ),
        Positioned.fill(child: _flightLayer()),
      ],
    );
    if (!_add) {
      return Scaffold(
        appBar: AppBar(title: const Text(CameraWords.scan)),
        body: SafeArea(child: page),
      );
    }
    return PopScope(
      canPop: !widget.confirmDiscard || !_holdsNewPhotos,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _cancel();
      },
      child: Scaffold(
        appBar: narrowBar(AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 96,
          leading: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _cancel,
              style: TextButton.styleFrom(
                foregroundColor: context.snout.ink,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
              ),
              child: Text(widget.cancelLabel),
            ),
          ),
          title: const Text(CameraWords.newDog),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpace.s),
              child: NextPill(
                count: _shots.length,
                onPressed: _shots.length >= kMinDogPhotos ? _next : null,
                onTooFew: () => showTooFewPhotos(context, _shots.length),
              ),
            ),
          ],
        )),
        body: SafeArea(child: page),
      ),
    );
  }

  /// The black viewfinder: square corners pencilled onto the paper, round
  /// 7's brackets and stamp in cream pencil (R9-10), the live chip on the
  /// brackets' top edge where round 8 had it, and round 8's controls.
  Widget _viewfinder() {
    final t = context.snout;
    final problem = session.problem;
    final dog = session.dogInFrame;
    final viewfinder = ClipRect(
      key: _viewfinderKey,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (problem != null)
              _ProblemView(problem: problem, onChoosePhoto: _gallery, onRetry: session.retry)
            else ...[
              _previewLayer(),
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(painter: FramePainter(color: t.camInk, seed: _add ? 'add' : 'scan')),
                ),
              ),
              IgnorePointer(
                child: EntryStampCorner(date: DateTime.now(), chip: dog != null),
              ),
              if (dog != null)
                LayoutBuilder(
                  builder: (context, box) => Stack(
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: LiveDogChip.topIn(box.biggest),
                        child: Center(child: LiveDogChip(dogInFrame: dog, aim: session.aim)),
                      ),
                    ],
                  ),
                ),
            ],
            if (_focusAt != null)
              _FocusSquare(key: ValueKey(_focusTaps), at: _focusAt!, color: t.highlighter),
            IgnorePointer(
              child: FadeTransition(
                opacity: _whiteFlash,
                child: const ColoredBox(color: Colors.white),
              ),
            ),
            if (problem == null)
              Positioned(
                top: 8,
                right: 8,
                child: _RoundButton(
                  label: 'Flash ${session.flash.name}',
                  onPressed: () {
                    Haptics.selection();
                    unawaited(session.cycleFlash());
                  },
                  child: FlashGlyph(mode: session.flash, color: t.camInk, lit: t.highlighter),
                ),
              ),
            Positioned(left: 0, right: 0, bottom: AppSpace.m, child: _hud()),
          ],
        ),
      ),
    );
    // The edge is pencil on the paper, outside the black.
    return CustomPaint(
      foregroundPainter: ViewfinderEdgePainter(color: t.ink, seed: _add ? 'vf-add' : 'vf-scan'),
      child: viewfinder,
    );
  }

  Widget _previewLayer() {
    final controller = session.controller;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Focus and zoom by touch: to a screen reader the whole picture was a
        // button with no name.
        excludeFromSemantics: true,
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
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              key: _previewBoundaryKey,
              child: controller == null || !controller.value.isInitialized
                  ? const SizedBox.expand()
                  : CameraCoverPreview(controller: controller),
            ),
            if (_frozenFrame != null)
              RawImage(image: _frozenFrame, fit: BoxFit.cover),
          ],
        ),
      );
    });
  }

  /// Zoom pills, round 7's hint line where there is no live chip (Android),
  /// then gallery thumb and shutter. The chip itself sits on the brackets.
  Widget _hud() {
    final t = context.snout;
    final zoom = session.zoom;
    final problem = session.problem;
    final dog = session.dogInFrame;
    // Large text needs the room, and "Choose a photo" does the same.
    if (problem != null && MediaQuery.textScalerOf(context).scale(10) > 13) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (zoom != null && problem == null)
          // Fixed 44 pt discs: larger text would be cut inside them.
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: kBarTextScale,
            child: ZoomPills(
              zoom: zoom,
              pinching: _pinching,
              onSelect: (p) {
                Haptics.selection();
                session.selectZoom(p);
              },
            ),
          ),
        if (problem == null && dog == null) ...[
          const SizedBox(height: 12),
          Text(
            CameraWords.pointAtDog,
            textAlign: TextAlign.center,
            style: (Theme.of(context).textTheme.labelSmall ?? const TextStyle())
                .copyWith(color: t.camInk, shadows: kCamTextHalo),
          ),
        ],
        if (problem == null) const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.l),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GalleryThumb(thumb: _galleryThumb, onTap: _gallery),
              if (problem == null)
                Shutter(
                  enabled: session.ready && !_capturing && !(_add && _full),
                  onPressed: _shutter,
                )
              else
                const SizedBox(width: 72, height: 72),
              const SizedBox(width: 44),
            ],
          ),
        ),
      ],
    );
  }
}

/// Round 7's viewfinder marks in cream pencil (R9-10): corner brackets
/// (22 pt arms) around a box centred a little above the middle, and a small
/// centre cross. Two passes each with a dark halo; the same strokes for one
/// [seed] every time (nothing jiggles).
class FramePainter extends CustomPainter {
  const FramePainter({required this.color, this.seed = 'scan'});

  final Color color;

  /// 'scan' or 'add': each camera keeps its own strokes.
  final String seed;

  /// The bracketed box inside a viewfinder of [size].
  static Rect boxIn(Size size) => Rect.fromCenter(
        center: Offset(size.width / 2, size.height * 0.42),
        width: size.width * 0.84,
        height: size.height * 0.56,
      );

  /// The marks as point lists: four brackets, then the cross's two strokes.
  static List<List<Offset>> marksIn(Size size) {
    final rect = boxIn(size);
    const arm = 22.0;
    const r = 6.0;
    List<Offset> corner(Offset c, double dx, double dy) =>
        [c + Offset(0, dy * arm), c, c + Offset(dx * arm, 0)];
    final c = rect.center;
    return [
      corner(rect.topLeft, 1, 1),
      corner(rect.topRight, -1, 1),
      corner(rect.bottomLeft, 1, -1),
      corner(rect.bottomRight, -1, -1),
      [c + const Offset(-r, 0), c + const Offset(r, 0)],
      [c + const Offset(0, -r), c + const Offset(0, r)],
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final marks = marksIn(size);
    for (var i = 0; i < marks.length; i++) {
      for (var pass = 0; pass < 2; pass++) {
        strokeCamPath(
          canvas,
          pencilPolyline(marks[i], seed: 'brackets-$seed/$i/$pass', jitter: pass == 0 ? 0.6 : 0.9),
          Paint()
            ..color = pass == 0 ? color : color.withValues(alpha: color.a * 0.7)
            ..strokeWidth = pass == 0 ? 2.2 : 1.0
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(FramePainter oldDelegate) => oldDelegate.color != color || oldDelegate.seed != seed;
}

/// The viewfinder's square edge drawn on the paper (R9-10): four ruled pencil
/// lines just outside the black, each overshooting its corner a little.
class ViewfinderEdgePainter extends CustomPainter {
  const ViewfinderEdgePainter({required this.color, required this.seed});

  final Color color;
  final String seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const o = 0.8; // half a stroke outside the black
    final w = size.width;
    final h = size.height;
    final sides = [
      (const Offset(-2, -o), Offset(w + 1.5, -o)),
      (Offset(w + o, -2.5), Offset(w + o, h + 1)),
      (Offset(w + 2, h + o), Offset(-1.5, h + o)),
      (Offset(-o, h + 2.5), const Offset(-o, -1)),
    ];
    for (var i = 0; i < sides.length; i++) {
      final (a, b) = sides[i];
      for (var pass = 0; pass < 2; pass++) {
        canvas.drawPath(
          Pencil.line(a, b, seed: '$seed/$i/$pass', jitter: pass == 0 ? 0.5 : 0.8),
          Paint()
            ..color = pass == 0 ? color : color.withValues(alpha: color.a * 0.7)
            ..strokeWidth = pass == 0 ? 1.8 : 0.9
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(ViewfinderEdgePainter old) => old.color != color || old.seed != seed;
}

/// "NEW ENTRY · 6 DEC 2026" as a pencilled stamp: cream mono caps inside a
/// loose cream box, both haloed for the preview.
class EntryStamp extends StatelessWidget {
  const EntryStamp({required this.date, super.key});

  static const padding = EdgeInsets.symmetric(horizontal: 9, vertical: 5);

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return CamPencil(
      painter: CamPencilPainter(seed: 'entry', color: t.camInk, shape: PencilShape.rect, width: 1.4, radius: 2),
      child: Padding(
        padding: padding,
        child: Text(
          newEntryStamp(date),
          style: (Theme.of(context).textTheme.labelSmall ?? const TextStyle())
              .copyWith(color: t.camInk, shadows: kCamTextHalo),
        ),
      ),
    );
  }
}

/// The stamp in the viewfinder's top left corner. It is left out when it would
/// run under the flash button or the live chip, as large text does: the chip
/// is the one that says something.
class EntryStampCorner extends StatelessWidget {
  const EntryStampCorner({required this.date, required this.chip, super.key});

  final DateTime date;

  /// Whether the live chip is there, under the stamp.
  final bool chip;

  static const _inset = 12.0;

  /// The flash button and the space round it.
  static const _flash = 60.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final words = TextPainter(
            text: TextSpan(
                text: newEntryStamp(date),
                style: Theme.of(context).textTheme.labelSmall),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final right = _inset + words.width + EntryStamp.padding.horizontal;
          final bottom = _inset + words.height + EntryStamp.padding.vertical;
          words.dispose();
          final fits = right <= box.maxWidth - _flash &&
              (!chip || bottom <= LiveDogChip.topIn(box.biggest));
          if (!fits) return const SizedBox.shrink();
          return Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: _inset, top: _inset),
              child: EntryStamp(date: date),
            ),
          );
        },
      );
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

/// "Dog in frame" (mint dot) or "No dog yet" (grey dot). In the camera it is
/// pencil only (R9-10, Vortex: no coloured background): a loose cream
/// outline, a pencil-ringed dot and cream mono caps, all haloed so they read
/// over any picture. It sits centred on the brackets' top edge, where round 8
/// had it, at a fixed width so the outline stays put while the words
/// cross-fade (150 ms). [compact] is the album's live tile: the small dark
/// pill saying "Dog".
class LiveDogChip extends StatelessWidget {
  const LiveDogChip({required this.dogInFrame, this.compact = false, this.aim, super.key});

  final bool dogInFrame;

  /// The album's live tile: smaller, and "Dog" only when there is one.
  final bool compact;

  /// Where the dog is. Said, not shown: "Dog on the left".
  final ValueListenable<DogAim>? aim;

  /// The camera chip's size: fits "DOG IN FRAME" and "NO DOG YET".
  static const Size labelSize = Size(164, 34);

  /// Where the chip's top goes in a viewfinder of [size]: centred on the
  /// brackets' top edge, but never up into the NEW ENTRY stamp.
  static double topIn(Size size) =>
      math.max(44, FramePainter.boxIn(size).top - labelSize.height / 2);

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = compact ? 'Dog' : (dogInFrame ? CameraWords.dogInFrame : CameraWords.noDogYet);
    final chip = ExcludeSemantics(child: compact ? _pill(t, text) : _label(context, t, text));
    final aim = this.aim;
    if (aim == null) return Semantics(liveRegion: true, label: text, child: chip);
    return ValueListenableBuilder<DogAim>(
      valueListenable: aim,
      builder: (context, where, child) =>
          Semantics(liveRegion: true, label: CameraWords.aim(where), child: child),
      child: chip,
    );
  }

  Widget _label(BuildContext context, SnoutTokens t, String text) {
    final mono = Theme.of(context).textTheme.labelSmall ?? const TextStyle();
    // At least [labelSize]: both phrases fit it, so the outline only grows
    // for larger text. No fill: the picture shows through.
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: labelSize.width, minHeight: labelSize.height),
      child: CamPencil(
        painter: CamPencilPainter(seed: 'live-chip', color: t.camInk, shape: PencilShape.stadium, width: 1.6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            child: FittedBox(
              key: ValueKey(dogInFrame),
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox.square(
                    dimension: 14,
                    child: CustomPaint(
                      painter: CamPencilPainter(
                        seed: 'live-dot',
                        color: t.camInk,
                        width: 1.2,
                        passes: 1,
                        fill: dogInFrame ? t.mint : const Color(0xFF8A90A0),
                        fillInset: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    text.toUpperCase(),
                    maxLines: 1,
                    style: mono.copyWith(
                      color: t.camInk,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.44,
                      shadows: kCamTextHalo,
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

  Widget _pill(SnoutTokens t, String text) => Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0x9E0A0C10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dogInFrame ? t.mint : const Color(0xFF8A90A0),
              ),
            ),
            const SizedBox(width: 5),
            Text(
              text,
              style: TextStyle(color: t.camInk, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
}

/// `.5  1×  2  3`: dark discs ringed in pencil (R9-10); the lit one is
/// yellow, ringed twice, and shows the live value while pinching ("1.7×").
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
              label: 'Zoom ${zoom.isLit(p) ? zoom.label : CameraZoom.presetLabel(p)}',
              excludeSemantics: true,
              onTap: () => onSelect(p),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(p),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: CamPencil(
                      painter: CamPencilPainter(
                        seed: 'zoom-${CameraZoom.presetLabel(p)}',
                        color: zoom.isLit(p) ? t.highlighter : t.camInk,
                        width: 1.3,
                        passes: zoom.isLit(p) ? 2 : 1,
                      ),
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

/// A 44 pt round control on the preview: a dark disc ringed in cream pencil.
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
          child: CamPencil(
            painter: CamPencilPainter(seed: 'flash', color: context.snout.camInk, width: 1.4),
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x59000000)),
              child: ExcludeSemantics(child: child),
            ),
          ),
        ),
      );
}

/// 72 pt shutter: a cream pencil ring (R9-10) round a cream disc that scales
/// to 0.92 on press (snappy).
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
    final disc = widget.size * 0.72;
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
          child: CamPencil(
            painter: CamPencilPainter(seed: 'shutter', color: ink, width: widget.size / 20),
            child: SizedBox.square(
              dimension: widget.size,
              child: Center(
                child: AnimatedScale(
                  scale: _down ? 0.92 : 1,
                  duration: AppMotion.durationOf(context, AppSprings.snappy),
                  curve: AppMotion.curveOf(context, AppSprings.snappy),
                  child: Container(
                    width: disc,
                    height: disc,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: ink),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The 44 pt gallery button: the newest library photo in a loose cream
/// pencil box (R9-10).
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
        child: CamPencil(
          painter: CamPencilPainter(seed: 'gthumb', color: t.camInk, shape: PencilShape.rect, radius: 4),
          child: Container(
            width: 44,
            height: 44,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0x590A0C10),
              borderRadius: BorderRadius.circular(4),
            ),
            child: thumb == null
                ? Icon(PhosphorIcons.images(), size: 20, color: t.camInk)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: Image.memory(
                      thumb!,
                      fit: BoxFit.cover,
                      width: 36,
                      height: 36,
                      cacheWidth: (36 * dpr).round(),
                      gaplessPlayback: true,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The yellow Next pill with a count badge; dimmed below [kMinDogPhotos].
class NextPill extends StatelessWidget {
  const NextPill({
    required this.count,
    required this.onPressed,
    this.onTooFew,
    super.key,
  });

  final int count;
  final VoidCallback? onPressed;

  /// A tap while dimmed: say what's missing rather than do nothing.
  final VoidCallback? onTooFew;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      // Still tappable when dimmed (it says what's missing), so a screen
      // reader hears the reason instead of a disabled button.
      enabled: enabled || onTooFew != null,
      label: '${CameraWords.next}, $count photos',
      hint: enabled ? null : CameraWords.tooFew(count),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed ?? onTooFew,
        child: AnimatedOpacity(
          opacity: enabled ? 1 : 0.4,
          duration: const Duration(milliseconds: 150),
          child: ExcludeSemantics(
            child: CamPencil(
              painter: CamPencilPainter(
                seed: 'next',
                color: t.onHighlighter,
                shape: PencilShape.stadium,
                width: 1.4,
                halo: false,
              ),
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
      ),
    );
  }
}

/// Add mode's photos, taped onto the paper under the camera (R9-7): 56 pt
/// prints from the left, KEY under the first, then (until [kMaxDogPhotos])
/// one dashed pencil slot with a drawn plus where the next photo lands; it
/// takes a photo when tapped ([onAdd]). A new one rises in (hero spring) and lands with a
/// light tap; one that flew here from the preview (a key in [flown], put on
/// its print) is just shown, and stays hidden while it is [landing] so the
/// flying copy takes its place.
class Filmstrip extends StatelessWidget {
  const Filmstrip({
    required this.shots,
    required this.onTap,
    this.flown = const {},
    this.landing,
    this.onAdd,
    super.key,
  });

  final List<CameraShot> shots;
  final ValueChanged<int> onTap;

  /// The empty slot was tapped: take a photo.
  final VoidCallback? onAdd;
  final Map<CameraShot, GlobalKey> flown;
  final CameraShot? landing;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // Room for the tape above a print and KEY below it.
      padding: const EdgeInsets.fromLTRB(AppSpace.l, 12, AppSpace.l, 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < math.min(shots.length + 1, math.max(shots.length, kMaxDogPhotos)); i++)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: i >= shots.length
                  ? Semantics(
                      button: onAdd != null,
                      label: CameraWords.addPhoto,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onAdd,
                        // The app's pencil kit (R9-10): a dashed slot
                        // with a drawn plus, like Pick's "New dog" tile.
                        child: SizedBox.square(
                          dimension: 56,
                          child: PencilBorder(
                            seed: 'cam-add-tile',
                            color: t.inkMuted,
                            shape: PencilShape.rect,
                            width: 1.4,
                            passes: 1,
                            radius: 2,
                            dash: const (5.0, 5.0),
                            child: Center(
                              child: PencilGlyphIcon(
                                PencilGlyph.plus,
                                size: 20,
                                seed: 'cam-add',
                                color: t.inkMuted,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  : _FlyIn(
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
    // Under Reduce Motion it fades in where it stays.
    final reduced = AppMotion.reduced(context);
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
          offset: Offset(0, reduced ? 0 : (1 - v) * 90),
          child: Transform.scale(
              scale: reduced ? 1 : 0.4 + 0.6 * v, child: child),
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
                  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2))],
                ),
                child: Image.memory(
                  shot.bytes,
                  fit: BoxFit.cover,
                  cacheWidth: (50 * dpr).round(),
                  gaplessPlayback: true,
                ),
              ),
              // A strip of tape holding it to the page.
              Positioned(
                top: -7,
                left: 13,
                child: Transform.rotate(
                  angle: -4 * math.pi / 180,
                  child: Container(width: 30, height: 12, color: t.tape),
                ),
              ),
              if (isKey)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: -18,
                  // The print's label already says "Key photo".
                  child: ExcludeSemantics(
                    child: Text(
                      'KEY',
                      textAlign: TextAlign.center,
                      style: (Theme.of(context).textTheme.labelSmall ?? const TextStyle()).copyWith(
                        color: t.inkMuted,
                        fontSize: 10,
                        letterSpacing: 0.8,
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
        // Scrolls where large text on a small phone needs more room.
        child: SingleChildScrollView(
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
                  child: const Text(CameraWords.openSettings, textAlign: TextAlign.center),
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
                child: const Text(CameraWords.choosePhoto, textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
