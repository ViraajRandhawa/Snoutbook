import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/skeleton.dart';
import '../../shell/presentation/main_shell.dart';

/// Live viewfinder with a framing guide. Fit the dog in the frame and tap the
/// shutter — capture is **always manual**.
///
/// The AI service detects and crops the dog server-side (identification
/// pipeline stage 1), so the photo should hold the whole dog, face visible.
/// An earlier version drew a nose outline; nose capture was dropped on
/// 2026-11-13 (ADR-0022), and a nose close-up fails the server's dog detector.
/// Nothing here detects anything: the frame is a pure aiming guide and the
/// human decides when to shoot (Principle 5). An earlier
/// version auto-captured on frame-to-frame stillness, which fired on *any*
/// held-still scene (a wall, a hand) with no relation to what was actually
/// framed — removed 2026-07-25 after real field testing showed exactly that.
class ScanCameraView extends StatefulWidget {
  const ScanCameraView({
    required this.onCaptured,
    required this.onPickGallery,
    super.key,
  });

  final ValueChanged<Uint8List> onCaptured;
  final VoidCallback onPickGallery;

  @override
  State<ScanCameraView> createState() => _ScanCameraViewState();
}

class _ScanCameraViewState extends State<ScanCameraView>
    with WidgetsBindingObserver {
  CameraController? _controller;

  bool _capturing = false;
  String? _error;

  // The camera runs only while the Scan tab is showing and the app is in the
  // foreground. Both start false; didChangeDependencies reads the tab and
  // _sync starts the camera once it is wanted.
  bool _tabActive = false;
  bool _resumed = true;
  bool _starting = false;

  bool get _wantsCamera => _tabActive && _resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = ShellTabScope.maybeIndexOf(context);
    _tabActive = tab == null || tab == ShellTab.scan;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Release the camera when backgrounded; other apps (and the OS) need it.
    _resumed = state == AppLifecycleState.resumed;
    _sync();
  }

  /// Brings the camera in line with [_wantsCamera]. Idempotent: it runs on
  /// every tab, lifecycle and dependency change.
  void _sync() {
    if (_wantsCamera) {
      if (_controller == null && !_starting && _error == null) _start();
    } else if (_controller != null) {
      _teardown();
    }
  }

  Future<void> _start() async {
    _starting = true;
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _error = 'no-camera');
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        // Enough detail for the dog crop without a 4K buffer per frame.
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted || !_wantsCamera) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _error = null;
      });
    } on CameraException catch (e) {
      // Permission denial is the overwhelmingly likely case here, and it's a
      // user state, not a crash.
      if (mounted) {
        setState(() => _error =
            e.code.toLowerCase().contains('permission') ? 'denied' : 'failed');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'failed');
    } finally {
      _starting = false;
    }
  }

  Future<void> _teardown() async {
    final controller = _controller;
    if (controller == null) return;
    setState(() => _controller = null);
    await controller.dispose();
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (_capturing || controller == null || !controller.value.isInitialized) {
      return;
    }
    setState(() => _capturing = true);

    try {
      final file = await controller.takePicture();
      final raw = await file.readAsBytes();
      // Every capture flow must go through the same normalize pipeline
      // (image_pipeline.dart) so a scan's embedding is comparable to a
      // registration photo's — a raw camera frame here (full resolution,
      // EXIF intact) previously produced a meaningfully different crop/
      // embedding than the same photo registered via the wizard, which
      // silently broke matching even on a genuine self-match (BUG-005 follow
      // -up, found 2026-07-25 field testing).
      final bytes = normalizeImage(raw);
      if (!mounted) return;
      widget.onCaptured(bytes);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _error = 'failed';
      });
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
      return const _CameraSkeleton();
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
          const CustomPaint(painter: _FramePainter()),
          Positioned(
            left: 0,
            right: 0,
            bottom: 18,
            child: _CaptureHud(
              capturing: _capturing,
              onShutter: _capture,
              onPickGallery: widget.onPickGallery,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown while the camera wakes up: the shape the viewfinder will fill, so the
/// preview arrives without the screen jumping.
class _CameraSkeleton extends StatelessWidget {
  const _CameraSkeleton();

  @override
  Widget build(BuildContext context) {
    return const SkeletonBlock(
      width: double.infinity,
      height: double.infinity,
      radius: AppRadius.card,
    );
  }
}

/// Manual shutter + gallery picker. The copy is the honest half of this
/// feature: it tells the user what to *do* ("line up, then tap"), never what
/// the app *knows*.
class _CaptureHud extends StatelessWidget {
  const _CaptureHud({
    required this.capturing,
    required this.onShutter,
    required this.onPickGallery,
  });

  final bool capturing;
  final VoidCallback onShutter;
  final VoidCallback onPickGallery;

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
            capturing ? 'Captured' : 'Fit the dog in the frame, then tap',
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
          ],
        ),
        const SizedBox(height: 14),
        _GalleryButton(onTap: onPickGallery),
      ],
    );
  }
}

/// A labeled button, not a bare icon — the gallery path needs to be findable,
/// not just present.
class _GalleryButton extends StatelessWidget {
  const _GalleryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.chip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(AppRadius.chip),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_rounded, color: Colors.white, size: 18),
            SizedBox(width: 8),
            Text(
              'Choose from gallery instead',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ],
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
          'We can’t use your camera',
          'Turn on camera access in Settings, or choose a photo instead.',
        ),
      'no-camera' => (
          '📷',
          'No camera found',
          'Choose a photo instead.',
        ),
      _ => (
          '😵',
          'Sorry, the camera didn’t open',
          'Try again, or choose a photo.',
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

/// The scan viewfinder overlay: a dimming scrim with a rounded-rectangle hole
/// and a white outline. **Purely static**: nothing detects a dog, so nothing
/// changes it (Principle 5).
class _FramePainter extends CustomPainter {
  const _FramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.42),
      width: size.width * 0.84,
      height: size.height * 0.56,
    );
    final frame = RRect.fromRectAndRadius(rect, const Radius.circular(24));

    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawRRect(frame, Paint()..blendMode = BlendMode.clear);
    canvas.restore();

    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) => false;
}
