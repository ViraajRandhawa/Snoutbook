import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../application/steadiness_detector.dart';
import 'nose_overlay.dart';

/// Live viewfinder with the dog-nose reticle. Line the nose up in the outline,
/// hold still, and it freezes and scans itself.
///
/// The auto-capture trigger is **stillness**, measured frame-to-frame by
/// [SteadinessDetector] — not nose detection. Nothing here can tell a nose from
/// a doorknob; the human aims and the app waits for a shot worth taking. Copy
/// on this screen says "hold steady", never "nose detected" (Principle 5 ·
/// TD-BETA-NOSE). If that copy ever drifts into claiming detection, it is a
/// defect, not a polish opportunity.
class NoseCameraView extends StatefulWidget {
  const NoseCameraView({
    required this.onCaptured,
    required this.onPickGallery,
    super.key,
  });

  final ValueChanged<Uint8List> onCaptured;
  final VoidCallback onPickGallery;

  @override
  State<NoseCameraView> createState() => _NoseCameraViewState();
}

class _NoseCameraViewState extends State<NoseCameraView>
    with WidgetsBindingObserver {
  CameraController? _controller;
  final _detector = SteadinessDetector();
  final _steadiness = ValueNotifier<double>(0);

  bool _streaming = false;
  bool _capturing = false;
  String? _error;

  /// Auto-capture needs an image stream, which the camera plugin doesn't
  /// implement on web. There, the reticle is a framing guide and the shutter is
  /// manual — degraded, still honest.
  bool get _canAutoCapture => !kIsWeb;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _steadiness.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    // Release the camera when backgrounded; other apps (and the OS) need it.
    if (state == AppLifecycleState.inactive) {
      _teardown();
    } else if (state == AppLifecycleState.resumed) {
      _start();
    }
  }

  Future<void> _start() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) setState(() => _error = 'no-camera');
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        // Enough detail for nose ridges without a 4K buffer per frame.
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _error = null;
      });
      if (_canAutoCapture) await _startStream(controller);
    } on CameraException catch (e) {
      // Permission denial is the overwhelmingly likely case here, and it's a
      // user state, not a crash.
      if (mounted) {
        setState(() => _error =
            e.code.toLowerCase().contains('permission') ? 'denied' : 'failed');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'failed');
    }
  }

  Future<void> _startStream(CameraController controller) async {
    if (_streaming) return;
    try {
      await controller.startImageStream(_onFrame);
      _streaming = true;
    } catch (_) {
      // No stream (unsupported device/platform) → manual shutter still works.
      _streaming = false;
    }
  }

  Future<void> _teardown() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    if (_streaming) {
      _streaming = false;
      try {
        await controller.stopImageStream();
      } catch (_) {
        // Already stopped — nothing to unwind.
      }
    }
    await controller.dispose();
    _detector.reset();
    _steadiness.value = 0;
  }

  void _onFrame(CameraImage image) {
    if (_capturing || image.planes.isEmpty) return;
    // planes[0] is the Y (luminance) plane in YUV420 — brightness only, which
    // is all the stillness comparison needs and a third of the bytes.
    final value = _detector.addFrame(image.planes.first.bytes);
    _steadiness.value = value;
    if (_detector.isSettled) _capture();
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (_capturing || controller == null || !controller.value.isInitialized) {
      return;
    }
    setState(() => _capturing = true);

    // Stop the stream first: taking a picture mid-stream is unreliable on
    // Android and wastes frames we're about to discard anyway.
    if (_streaming) {
      _streaming = false;
      try {
        await controller.stopImageStream();
      } catch (_) {
        // Best effort — the capture below is what matters.
      }
    }

    try {
      final file = await controller.takePicture();
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      widget.onCaptured(bytes);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _error = 'failed';
      });
      _detector.reset();
      _steadiness.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return _CameraProblem(
        reason: _error!,
        onRetry: () {
          setState(() => _error = null);
          _start();
        },
        onPickGallery: widget.onPickGallery,
      );
    }

    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: controller.value.previewSize?.height ?? 1080,
              height: controller.value.previewSize?.width ?? 1920,
              child: CameraPreview(controller),
            ),
          ),
          ValueListenableBuilder<double>(
            valueListenable: _steadiness,
            builder: (context, steadiness, _) => CustomPaint(
              painter: NoseOverlayPainter(steadiness: steadiness),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 18,
            child: ValueListenableBuilder<double>(
              valueListenable: _steadiness,
              builder: (context, steadiness, _) => _CaptureHud(
                steadiness: steadiness,
                capturing: _capturing,
                autoCapture: _canAutoCapture && _streaming,
                onShutter: _capture,
                onPickGallery: widget.onPickGallery,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Guidance + manual shutter. The copy is the honest half of this feature: it
/// tells the user what to *do* ("hold steady"), never what the app *knows*.
class _CaptureHud extends StatelessWidget {
  const _CaptureHud({
    required this.steadiness,
    required this.capturing,
    required this.autoCapture,
    required this.onShutter,
    required this.onPickGallery,
  });

  final double steadiness;
  final bool capturing;
  final bool autoCapture;
  final VoidCallback onShutter;
  final VoidCallback onPickGallery;

  String get _hint {
    if (capturing) return 'Got it! 📸';
    if (!autoCapture) return 'Line up their nose, then tap';
    if (steadiness >= 1.0) return 'Perfect — hold it!';
    if (steadiness > 0.35) return 'Nearly… keep still';
    return 'Line up their nose and hold steady';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(AppRadius.chip),
          ),
          child: Text(
            _hint,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _RoundIcon(
              icon: Icons.photo_library_rounded,
              onTap: onPickGallery,
              tooltip: 'Choose from gallery',
            ),
            const SizedBox(width: 26),
            // Always available: auto-capture is an assist, never a cage. If the
            // dog won't hold still, the human still gets their shot.
            GestureDetector(
              onTap: capturing ? null : onShutter,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                ),
                child: Center(
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: capturing ? AppColors.clover : AppColors.honey,
                      shape: BoxShape.circle,
                    ),
                    child: capturing
                        ? const Icon(Icons.check_rounded,
                            color: Colors.white, size: 24)
                        : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 26),
            const SizedBox(width: 44),
          ],
        ),
      ],
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.5),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    );
  }
}

/// Camera unavailable. Every branch offers the gallery, so a denied permission
/// never dead-ends the scan.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({
    required this.reason,
    required this.onRetry,
    required this.onPickGallery,
  });

  final String reason;
  final VoidCallback onRetry;
  final VoidCallback onPickGallery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (emoji, title, subtitle) = switch (reason) {
      'denied' => (
          '🔒',
          'PawID can’t see',
          'Camera access is off. Turn it on in Settings, or pick a photo you’ve '
              'already taken.',
        ),
      'no-camera' => (
          '📷',
          'No camera here',
          'This device doesn’t have a camera we can use — pick a photo instead.',
        ),
      _ => (
          '😵',
          'The camera stalled',
          'Something went wrong opening the camera. Try again, or pick a photo.',
        ),
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 52)),
            const SizedBox(height: 14),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style:
                  theme.textTheme.bodyMedium?.copyWith(color: AppColors.mocha),
            ),
            const SizedBox(height: AppSpace.l),
            FilledButton.icon(
              onPressed: onPickGallery,
              icon: const Icon(Icons.photo_library_rounded),
              label: const Text('Choose a photo'),
            ),
            const SizedBox(height: 10),
            if (reason != 'no-camera')
              TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
