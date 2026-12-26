import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../features/shell/presentation/main_shell.dart';
import '../images/image_pipeline.dart' show normalizeImage;
import 'camera_gate.dart';
import 'camera_shot.dart';
import 'camera_zoom.dart';
import 'dog_aim.dart';
import 'live_dog_detector.dart';

/// Why there is no preview.
enum CameraProblem {
  /// The person said no to the camera (or a profile forbids it).
  denied,

  /// The phone has no camera (an iPad without one, a simulator).
  noCamera,

  /// The camera wouldn't start (in use by another app, a plugin error).
  failed,
}

/// The flash settings the camera cycles through: off → auto → on.
const List<FlashMode> kFlashCycle = [FlashMode.off, FlashMode.auto, FlashMode.always];

/// Starts and stops of the one physical camera, one at a time: the album's
/// live tile lets go while the full camera opens over it, and AVFoundation
/// doesn't like two sessions fighting over a lens.
///
/// Also tracks the live camera holder ([claim] / [release] / [releaseCurrent])
/// so an incoming session always releases an outgoing controller before calling
/// `initialize()`, even when route push/pop callbacks fire out of order or a
/// teardown waits for a preview frame.
abstract final class CameraLock {
  static Future<void> _tail = Future<void>.value();
  static Object? _holder;
  static Future<void> Function()? _evict;

  static Future<T> run<T>(Future<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// True when [token] is still the physical camera's live holder.
  static bool isHolder(Object token) => identical(_holder, token);

  /// Records [token] as the physical camera's live holder, with [evict] to
  /// drop its preview and dispose it if another session takes over first.
  /// Call inside [run] after [releaseCurrent].
  static void claim(Object token, Future<void> Function() evict) {
    _holder = token;
    _evict = evict;
  }

  /// Releases the current holder (if any) before returning. Call inside [run].
  static Future<void> releaseCurrent() async {
    final evict = _evict;
    _holder = null;
    _evict = null;
    if (evict != null) await evict();
  }

  /// Releases [token] if it is still the active holder. Call inside [run].
  static Future<void> release(Object token) async {
    if (!identical(_holder, token)) return;
    await releaseCurrent();
  }

  @visibleForTesting
  static bool get hasHolder => _holder != null;

  /// A widget test's clock stops with the test, so a camera job it left behind
  /// would hold up the next test's.
  @visibleForTesting
  static void reset() {
    _tail = Future<void>.value();
    _holder = null;
    _evict = null;
  }
}

/// One live camera: the controller, its lenses and zoom, flash, focus, the
/// live dog chip, and the rules for when it runs. Widgets drive [wanted] (see
/// [CameraGateBinding]) and draw from it; it never builds anything itself.
class CameraSession extends ChangeNotifier {
  CameraSession({
    this.preset = ResolutionPreset.high,
    bool detectDogs = true,
  }) : _detectDogs = detectDogs && LiveDogDetector.supported;

  /// Enough detail for the dog crop (normalizeImage keeps 1280 px) without a
  /// 4K buffer per streamed frame.
  final ResolutionPreset preset;
  final bool _detectDogs;

  CameraController? _controller;
  /// The controller whose image stream we started and have not yet stopped.
  /// Guarded so concurrent teardown, lens switch and dispose never cancel the
  /// same EventChannel stream twice ("No active stream to cancel").
  CameraController? _streaming;
  CameraZoom? _zoom;
  CameraProblem? _problem;
  CameraDescription? _wide;
  CameraDescription? _ultra;
  ZoomLens _lens = ZoomLens.wide;
  FlashMode _flash = FlashMode.off;
  LiveDogDetector? _detector;
  bool _dog = false;
  final ValueNotifier<DogAim> _aim = ValueNotifier(DogAim.none);

  bool _wanted = false;
  int _wantedEpoch = 0;
  bool _starting = false;
  bool _disposed = false;
  bool _evicted = false;
  bool _applying = false;
  bool _applyAgain = false;
  bool _switching = false;

  /// Optional hook run right before [setDescription] during a lens switch so
  /// the UI can hold the last preview frame over the hardware swap.
  Future<void> Function()? onBeforeLensSwitch;

  /// The running controller, or null (starting, stopped, or a [problem]).
  CameraController? get controller => _switching ? null : _controller;

  /// True while swapping between the wide and ultra-wide lenses.
  bool get switching => _switching;

  /// Null when the lens can't zoom (or won't say).
  CameraZoom? get zoom => _zoom;

  CameraProblem? get problem => _problem;

  FlashMode get flash => _flash;

  /// The live chip: null when it isn't offered here (Android, tests), so the
  /// chip is hidden rather than stuck on "No dog yet".
  bool? get dogInFrame => _detectDogs ? _dog : null;

  /// Where the dog is, for somebody who aims by ear. Apart from the rest, so
  /// a new word rebuilds the chip's spoken label and nothing else.
  ValueListenable<DogAim> get aim => _aim;

  bool get ready => controller?.value.isInitialized ?? false;

  /// Whether the camera should run now. Idempotent; call on every change.
  set wanted(bool value) {
    final wasWanted = _wanted;
    _wanted = value;
    if (value != wasWanted) _wantedEpoch++;
    if (value && !wasWanted) {
      // Returning to this camera clears an eviction from a route that pushed
      // over it and lets a transient start failure try again once.
      _evicted = false;
      if (_problem == CameraProblem.failed) _problem = null;
    }
    _sync();
  }

  /// After [problem]: look again (the person may have allowed it in Settings).
  void retry() {
    if (_problem == null && !_evicted) return;
    _problem = null;
    _evicted = false;
    _notify();
    _sync();
  }

  void _sync() {
    if (_disposed) return;
    if (_wanted) {
      if (_controller == null && !_starting && _problem == null && !_evicted) {
        unawaited(_start());
      }
    } else if (_controller != null) {
      unawaited(_teardown());
    }
  }

  Future<void> _start() async {
    _starting = true;
    final startEpoch = _wantedEpoch;
    try {
      await CameraLock.run(() async {
        if (!_wanted || _disposed) return;
        // Release any session still holding the physical lens before starting
        // this one (for example, Scan before its cover animation ticks, or a
        // popped camera before its route entry disposes).
        await CameraLock.releaseCurrent();
        if (!_wanted || _disposed) return;
        final cameras = await availableCameras();
        if (!_wanted || _disposed) return;
        if (cameras.isEmpty) {
          _problem = CameraProblem.noCamera;
          return;
        }
        final backs = cameras
            .where((c) => c.lensDirection == CameraLensDirection.back)
            .toList();
        final pool = backs.isEmpty ? cameras : backs;
        _wide = pool.firstWhere(
          (c) => c.lensType == CameraLensType.wide,
          orElse: () => pool.first,
        );
        // Only where lenses are listed one by one (iPhone): the ultra-wide is
        // its own camera, reached by pinching below 1x.
        _ultra = _wide!.lensType == CameraLensType.wide
            ? backs.where((c) => c.lensType == CameraLensType.ultraWide).firstOrNull
            : null;
        final controller = _newController(_wide!);
        CameraLock.claim(controller, () => _evictController(controller));
        try {
          await controller.initialize();
          // A permission dialog triggers inactive -> resumed while initialize()
          // is in flight, which can leave AVFoundation's first session frozen.
          // Release this controller so finally -> _sync() opens a clean one.
          if (!_wanted || _disposed || _wantedEpoch != startEpoch) {
            await CameraLock.release(controller);
            return;
          }
          _zoom = await _zoomFor(controller, hasUltra: _ultra != null);
          await _quietly(() => controller.setFlashMode(_flash));
          if (!_wanted || _disposed || _wantedEpoch != startEpoch) {
            await CameraLock.release(controller);
            return;
          }
        } catch (_) {
          await CameraLock.release(controller);
          rethrow;
        }
        _controller = controller;
        _lens = ZoomLens.wide;
        _problem = null;
        await _startStream(controller);
      });
    } on CameraException catch (e) {
      _problem = _problemOf(e.code);
    } catch (_) {
      _problem = CameraProblem.failed;
    } finally {
      _starting = false;
      _notify();
      _sync();
    }
  }

  CameraController _newController(CameraDescription lens) => CameraController(
        lens,
        preset,
        enableAudio: false,
        // NV12 on iOS: what Vision takes straight, no conversion.
        imageFormatGroup: _detectDogs ? ImageFormatGroup.yuv420 : null,
      );

  static CameraProblem _problemOf(String code) {
    final c = code.toLowerCase();
    return c.contains('denied') ||
            c.contains('permission') ||
            c.contains('restricted')
        ? CameraProblem.denied
        : CameraProblem.failed;
  }

  static Future<CameraZoom?> _zoomFor(
    CameraController controller, {
    required bool hasUltra,
  }) async {
    try {
      final wide = (
        min: await controller.getMinZoomLevel(),
        max: await controller.getMaxZoomLevel(),
      );
      // The ultra-wide is only ever asked for 1x–2x (0.5x–1x in display
      // units), which every one of them does.
      final zoom = CameraZoom(
        wide: wide,
        ultraWide: hasUltra ? (min: 1.0, max: 2.0) : null,
      );
      return zoom.canZoom ? zoom : null;
    } catch (_) {
      return null; // zoom is a nicety: the camera works without it
    }
  }

  Future<void> _startStream(CameraController controller) async {
    if (!_detectDogs ||
        !controller.supportsImageStreaming() ||
        identical(_streaming, controller) ||
        controller.value.isStreamingImages) {
      return;
    }
    final detector = _detector ??= LiveDogDetector(
      onChanged: (dog) {
        _dog = dog;
        _notify();
      },
      onAim: (aim) {
        if (!_disposed) _aim.value = aim;
      },
    );
    detector.resume();
    _streaming = controller;
    try {
      await controller.startImageStream(detector.onFrame);
    } catch (_) {
      if (identical(_streaming, controller)) _streaming = null;
    }
  }

  Future<void> _stopStream(CameraController controller) async {
    if (!identical(_streaming, controller)) return;
    _streaming = null;
    await _quietly(controller.stopImageStream);
  }

  Future<void> _teardown() async {
    final controller = _controller;
    if (controller == null) return;
    _controller = null;
    _zoom = null;
    _detector?.pause();
    _dog = false;
    if (!_disposed) _aim.value = DogAim.none;
    _notify();
    // Wait for the frame that drops the preview *inside* CameraLock so no
    // other session (or a quick restart of this one) can initialize the lens
    // before this controller stops streaming and disposes.
    await CameraLock.run(() async {
      if (!CameraLock.isHolder(controller)) return;
      await _waitForPreviewFrame();
      await CameraLock.release(controller);
    });
    _sync();
  }

  Future<void> _evictController(CameraController controller) async {
    if (identical(_controller, controller)) {
      if (_wanted && !_disposed) _evicted = true;
      _controller = null;
      _zoom = null;
      _detector?.pause();
      _dog = false;
      if (!_disposed) _aim.value = DogAim.none;
      _notify();
      await _waitForPreviewFrame();
    }
    await _disposeController(controller);
  }

  static Future<void> _waitForPreviewFrame() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (SchedulerBinding.instance.hasScheduledFrame &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  Future<void> _disposeController(CameraController controller) async {
    await _stopStream(controller);
    await _quietly(controller.dispose);
  }

  // ---- Zoom ----------------------------------------------------------------

  void pinchStart() => _zoom?.startPinch();

  void pinch(double scale) {
    if (_zoom?.pinch(scale) ?? false) _zoomChanged();
  }

  void selectZoom(double preset) {
    if (_zoom?.select(preset) ?? false) _zoomChanged();
  }

  /// Double tap: 1x ⇄ 2x.
  void toggleZoom() {
    if (_zoom?.toggle() ?? false) _zoomChanged();
  }

  void _zoomChanged() {
    _notify();
    unawaited(_applyZoom());
  }

  /// Sends the zoom to the camera, latest value wins: while one call is out,
  /// later pinch steps only mark that another is due.
  Future<void> _applyZoom() async {
    if (_applying) {
      _applyAgain = true;
      return;
    }
    _applying = true;
    try {
      do {
        _applyAgain = false;
        final zoom = _zoom;
        final controller = _controller;
        if (zoom == null || controller == null || _disposed) break;
        if (zoom.lens != _lens) {
          final lens = zoom.lens == ZoomLens.ultraWide ? _ultra : _wide;
          if (lens == null) break;
          await _switchLens(controller, lens);
          if (_controller != controller) break;
          _lens = zoom.lens;
        }
        await _quietly(() => controller.setZoomLevel(zoom.factor));
      } while (_applyAgain);
    } finally {
      _applying = false;
    }
  }

  Future<void> _switchLens(
    CameraController controller,
    CameraDescription lens,
  ) async {
    final before = onBeforeLensSwitch;
    if (before != null) {
      await before();
      if (_disposed || !_wanted || !identical(_controller, controller)) return;
    }
    _switching = true;
    _notify();
    try {
      await CameraLock.run(() async {
        if (_disposed || !_wanted || !identical(_controller, controller)) return;
        await _stopStream(controller);
        await controller.setDescription(lens);
      });
      // Bring the live preview back as soon as the hardware swap finishes
      // rather than waiting for flash and image-stream setup.
      _switching = false;
      _notify();
      if (_disposed || !_wanted || !identical(_controller, controller)) return;
      await _quietly(() => controller.setFlashMode(_flash));
      await _startStream(controller);
    } catch (_) {
      // The lens wouldn't switch: stay where we are.
    } finally {
      if (_switching) {
        _switching = false;
        _notify();
      }
    }
  }

  // ---- Focus, flash, shutter -----------------------------------------------

  /// Tap to focus and expose at [point], fractions of the preview as shown
  /// (top-left origin; see [previewPoint]).
  Future<void> focus(Offset point) async {
    final controller = _ready;
    if (controller == null) return;
    final p = Offset(point.dx.clamp(0.0, 1.0), point.dy.clamp(0.0, 1.0));
    if (controller.value.focusPointSupported) {
      await _quietly(() => controller.setFocusPoint(p));
    }
    if (controller.value.exposurePointSupported) {
      await _quietly(() => controller.setExposurePoint(p));
    }
  }

  CameraController? get _ready =>
      (_controller?.value.isInitialized ?? false) && !_switching ? _controller : null;

  /// off → auto → on → off. In memory only: every camera opens with it off.
  Future<void> cycleFlash() async {
    _flash = kFlashCycle[(kFlashCycle.indexOf(_flash) + 1) % kFlashCycle.length];
    _notify();
    final controller = _ready;
    if (controller != null) {
      await _quietly(() => controller.setFlashMode(_flash));
    }
  }

  /// Takes a photo and prepares it (ADR-0014) off the UI isolate. Null when
  /// there is no camera, a photo is already being taken, or it failed.
  Future<CameraShot?> capture() async {
    final controller = _ready;
    if (controller == null || controller.value.isTakingPicture) return null;
    final takenAt = DateTime.now();
    try {
      final file = await controller.takePicture();
      final raw = await file.readAsBytes();
      // The same pipeline as every other photo, so a scan's embedding is
      // comparable to a registration's (BUG-005 follow-up).
      final Uint8List bytes = await compute(normalizeImage, raw);
      return CameraShot(bytes: bytes, source: ShotSource.camera, takenAt: takenAt);
    } catch (_) {
      return null;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted = false;
    _detector?.dispose();
    _aim.dispose();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(CameraLock.run(() => CameraLock.release(controller)));
    }
    super.dispose();
  }
}

Future<void> _quietly(Future<void> Function() job) async {
  try {
    await job();
  } catch (_) {
    // A camera nicety (flash, zoom, focus, stream) that failed is not a failure.
  }
}

/// Where a tap at [tap] in a [box] lands on a preview of [preview] size drawn
/// with BoxFit.cover and centred: fractions of the preview, top-left origin,
/// what `setFocusPoint` takes. [preview] is the size as drawn (portrait on a
/// portrait phone).
Offset previewPoint({
  required Size box,
  required Size preview,
  required Offset tap,
}) {
  if (preview.isEmpty || box.isEmpty) {
    return const Offset(0.5, 0.5);
  }
  final scale = math.max(box.width / preview.width, box.height / preview.height);
  final drawn = Size(preview.width * scale, preview.height * scale);
  final dx = (box.width - drawn.width) / 2;
  final dy = (box.height - drawn.height) / 2;
  return Offset(
    ((tap.dx - dx) / drawn.width).clamp(0.0, 1.0),
    ((tap.dy - dy) / drawn.height).clamp(0.0, 1.0),
  );
}

/// Wires a [CameraSession] to where it lives: it runs only while its tab (if
/// it is in the tab shell) is showing, the app is in the foreground, and no
/// page is pushed over it. Anything else releases the camera, so the
/// camera-in-use dot goes off.
mixin CameraGateBinding<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  CameraSession get session;

  /// The shell tab this camera belongs to, or null for "any" (a full-screen
  /// page outside the shell).
  int? get shellTab => null;

  final CameraGate _gate = CameraGate();
  List<Animation<double>> _covers = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = ShellTabScope.maybeIndexOf(context);
    final mine = shellTab;
    _gate.tabActive = tab == null || mine == null || tab == mine;

    // Covered when a page goes over this one: on the root navigator over the
    // whole shell (the shell's cover), or on this route's own navigator (a
    // tab's pushed page, a scan result).
    final covers = [
      ShellTabScope.coverOf(context),
      ModalRoute.of(context)?.secondaryAnimation,
    ].whereType<Animation<double>>().toList();
    if (!_sameCovers(covers)) {
      for (final c in _covers) {
        c.removeListener(_onCover);
      }
      _covers = covers;
      for (final c in _covers) {
        c.addListener(_onCover);
      }
    }
    _gate.coveredByRoute = _coveredNow;
    session.wanted = _gate.wanted;
  }

  bool _sameCovers(List<Animation<double>> next) =>
      next.length == _covers.length &&
      [for (var i = 0; i < next.length; i++) identical(next[i], _covers[i])]
          .every((same) => same);

  bool get _coveredNow => _covers.any((c) => c.value > 0);

  /// About to push a page that needs the camera itself (the album's live
  /// tile opening the full camera): let go now, before the new page's camera
  /// starts, rather than when the push animation begins. Released as if
  /// covered, so the uncover brings it back.
  void releaseForCover() {
    _gate.coveredByRoute = true;
    session.wanted = _gate.wanted;
  }

  /// After a push that might never have happened: read the covers again.
  void resyncCover() {
    if (!mounted) return;
    _gate.coveredByRoute = _coveredNow;
    session.wanted = _gate.wanted;
  }

  void _onCover() {
    final covered = _coveredNow;
    if (covered == _gate.coveredByRoute) return;
    _gate.coveredByRoute = covered;
    session.wanted = _gate.wanted;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _gate.appResumed) return;
    _gate.appResumed = resumed;
    // The permission may have been switched on in Settings: look again.
    if (resumed) session.retry();
    session.wanted = _gate.wanted;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in _covers) {
      c.removeListener(_onCover);
    }
    super.dispose();
  }
}
