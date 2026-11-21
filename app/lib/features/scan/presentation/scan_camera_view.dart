import 'dart:typed_data';

import 'package:app_settings/app_settings.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/images/image_pipeline.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/skeleton.dart';
import '../../shell/presentation/main_shell.dart';
import 'camera_gate.dart';
import 'camera_zoom.dart';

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
  // Null until the lens reports its range, and when it can't zoom at all.
  CameraZoom? _zoom;

  bool _capturing = false;
  String? _error;

  // The camera runs only while [_gate] says so: the Scan tab is showing, the
  // app is in the foreground, and no page is pushed over the shell. The gate
  // starts closed; didChangeDependencies opens its inputs and _sync starts the
  // camera once it is wanted.
  final _gate = CameraGate();
  bool _starting = false;

  // Animation of the route covering this shell: 0 when nothing is pushed over
  // it, rising to 1 while a page sits on top.
  Animation<double>? _cover;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = ShellTabScope.maybeIndexOf(context);
    _gate.tabActive = tab == null || tab == ShellTab.scan;

    // Inside the shell the cover comes from the shell route; outside it, fall
    // back to this route's own animation.
    final cover = ShellTabScope.coverOf(context) ??
        ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(cover, _cover)) {
      _cover?.removeListener(_onCover);
      _cover = cover;
      _cover?.addListener(_onCover);
    }
    _gate.coveredByRoute = (_cover?.value ?? 0) > 0;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cover?.removeListener(_onCover);
    _controller?.dispose();
    super.dispose();
  }

  void _onCover() {
    final covered = (_cover?.value ?? 0) > 0;
    if (covered == _gate.coveredByRoute) return;
    _gate.coveredByRoute = covered;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _gate.appResumed) return;
    _gate.appResumed = resumed;
    if (resumed && _error != null) {
      // The permission may have been switched on in Settings: look again.
      setState(() => _error = null);
    }
    _sync();
  }

  /// Brings the camera in line with the gate. Idempotent: it runs on every
  /// tab, route, lifecycle and dependency change.
  void _sync() {
    if (_gate.wanted) {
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
      if (!mounted || !_gate.wanted) {
        await controller.dispose();
        return;
      }
      final zoom = await _zoomFor(controller);
      if (!mounted || !_gate.wanted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _zoom = zoom;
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

  /// The lens's zoom range, or null when it has none (or won't say).
  static Future<CameraZoom?> _zoomFor(CameraController controller) async {
    try {
      final zoom = CameraZoom(
        min: await controller.getMinZoomLevel(),
        max: await controller.getMaxZoomLevel(),
      );
      return zoom.canZoom ? zoom : null;
    } catch (_) {
      return null; // zoom is a nicety: the camera works without it
    }
  }

  void _applyZoom(bool changed) {
    final zoom = _zoom;
    final controller = _controller;
    if (!changed || zoom == null || controller == null) return;
    setState(() {});
    controller.setZoomLevel(zoom.level).catchError((Object _) {});
  }

  Future<void> _teardown() async {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      _controller = null;
      _zoom = null;
    });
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
      // The camera was released under the shutter (a page was pushed over the
      // scan): not a failure, just stop waiting.
      if (_controller == null) {
        setState(() => _capturing = false);
        return;
      }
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
        onOpenSettings: () => AppSettings.openAppSettings(),
      );
    }

    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const _CameraSkeleton();
    }

    final t = context.snout;
    // Full bleed: no card, no radius. The camera is the only thing on this
    // screen that is not paper (DESIGN-notebook.md, Scan screen).
    final zoom = _zoom;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: zoom == null ? null : (_) => zoom.startPinch(),
          onScaleUpdate: zoom == null
              ? null
              : (d) {
                  if (d.pointerCount >= 2) _applyZoom(zoom.pinch(d.scale));
                },
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: controller.value.previewSize?.height ?? 1080,
              height: controller.value.previewSize?.width ?? 1920,
              child: CameraPreview(controller),
            ),
          ),
        ),
        CustomPaint(painter: _FramePainter(color: t.camInk)),
        Positioned(
          left: 16,
          top: 16,
          child: Text(
            'NEW ENTRY · ${_todayLabel()}',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: t.camInk),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 18,
          child: _CaptureHud(
            capturing: _capturing,
            onShutter: _capture,
            onPickGallery: widget.onPickGallery,
            zoom: zoom == null || zoom.presets.length < 2
                ? null
                : _ZoomPills(
                    zoom: zoom,
                    onSelect: (p) => _applyZoom(zoom.select(p)),
                  ),
          ),
        ),
      ],
    );
  }

  /// "14 NOV 2026": the date only. No location is asked for.
  static String _todayLabel() {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    final d = DateTime.now();
    return '${d.day} ${months[d.month - 1]} ${d.year}';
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
      radius: 0,
    );
  }
}

/// Manual shutter + gallery picker. The copy is the honest half of this
/// feature: it tells the user what to *do* ("point, then tap"), never what the
/// app *knows*.
class _CaptureHud extends StatelessWidget {
  const _CaptureHud({
    required this.capturing,
    required this.onShutter,
    required this.onPickGallery,
    this.zoom,
  });

  final bool capturing;
  final VoidCallback onShutter;
  final VoidCallback onPickGallery;
  final Widget? zoom;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (zoom != null) ...[zoom!, const SizedBox(height: 12)],
        Text(
          capturing ? 'CAPTURED' : 'POINT AT A DOG’S FACE',
          style: Theme.of(context)
              .textTheme
              .labelSmall
              ?.copyWith(color: t.camInk),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          onTap: capturing ? null : onShutter,
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: t.camInk, width: 3),
            ),
            child: Center(
              child: capturing
                  ? Icon(PhosphorIcons.check(), color: t.camInk, size: 26)
                  : Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: t.camInk,
                        shape: BoxShape.circle,
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _GalleryButton(onTap: onPickGallery),
      ],
    );
  }
}

/// 1× and 2×. The lit pill is the highest preset at or below the current zoom,
/// and it shows the live level while a pinch sits between steps ("1.4×").
class _ZoomPills extends StatelessWidget {
  const _ZoomPills({required this.zoom, required this.onSelect});

  final CameraZoom zoom;
  final ValueChanged<double> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final presets = zoom.presets;
    var lit = 0;
    for (var i = 0; i < presets.length; i++) {
      if (presets[i] <= zoom.level + 0.05) lit = i;
    }
    final style = Theme.of(context).textTheme.labelSmall;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < presets.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Semantics(
              button: true,
              label: 'Zoom ${i + 1}×',
              child: GestureDetector(
                onTap: () => onSelect(presets[i]),
                child: Container(
                  key: ValueKey('zoom-${i + 1}x'),
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == lit ? t.camInk : null,
                    border: Border.all(color: t.camInk, width: 1.5),
                  ),
                  child: Text(
                    i == lit ? zoom.label : '${i + 1}×',
                    style: style?.copyWith(
                      color: i == lit ? Colors.black : t.camInk,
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

/// A labelled button, framed in camera ink, not a bare icon: the gallery path
/// needs to be findable, not just present.
class _GalleryButton extends StatelessWidget {
  const _GalleryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: t.camInk, width: 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(PhosphorIcons.images(), color: t.camInk, size: 18),
            const SizedBox(width: 8),
            Text(
              'Choose from gallery instead',
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: t.camInk),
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
    required this.onOpenSettings,
  });

  final String reason;
  final VoidCallback onRetry;
  final VoidCallback onPickGallery;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final (icon, title, subtitle) = switch (reason) {
      'denied' => (
          PhosphorIcons.lock(),
          'We can’t use your camera',
          'Turn on camera access in Settings, or choose a photo instead.',
        ),
      'no-camera' => (
          PhosphorIcons.camera(),
          'No camera found',
          'Choose a photo instead.',
        ),
      _ => (
          PhosphorIcons.warning(),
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
            Icon(icon, size: 40, color: t.inkMuted),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: t.inkMuted),
            ),
            const SizedBox(height: AppSpace.l),
            FilledButton.icon(
              onPressed: onPickGallery,
              icon: Icon(PhosphorIcons.images()),
              label: const Text('Choose a photo'),
            ),
            if (reason == 'denied') ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onOpenSettings,
                icon: Icon(PhosphorIcons.gear()),
                label: const Text('Open Settings'),
              ),
            ],
            const SizedBox(height: 10),
            if (reason != 'no-camera')
              TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

/// The viewfinder: four 2 pt corner marks and a small centre crosshair, in
/// camera ink. **Purely static**: nothing detects a dog, so nothing changes it
/// (Principle 5). No scrim, no outline box.
class _FramePainter extends CustomPainter {
  const _FramePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.42),
      width: size.width * 0.84,
      height: size.height * 0.56,
    );
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    const arm = 22.0;
    void corner(Offset c, double dx, double dy) {
      canvas.drawLine(c, c + Offset(dx * arm, 0), paint);
      canvas.drawLine(c, c + Offset(0, dy * arm), paint);
    }

    corner(rect.topLeft, 1, 1);
    corner(rect.topRight, -1, 1);
    corner(rect.bottomLeft, 1, -1);
    corner(rect.bottomRight, -1, -1);

    final centre = rect.center;
    const r = 6.0;
    canvas.drawLine(centre + const Offset(-r, 0), centre + const Offset(r, 0), paint);
    canvas.drawLine(centre + const Offset(0, -r), centre + const Offset(0, r), paint);
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) => oldDelegate.color != color;
}
