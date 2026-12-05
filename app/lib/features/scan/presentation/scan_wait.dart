import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/decode_width.dart';

/// The wait while a scan is checked (Vortex, 2026-11-16: "cover that with
/// something captivating so we can make the app feel not stuck").
///
/// The photo is "read" by a highlighter sweep inside viewfinder corners, a
/// trail of paw prints sniffs along under it, and a status line changes over
/// time. Two honesty rules hold it together:
///  * **No progress numbers.** The app cannot know how far along the service
///    is, so nothing here counts up or fills. The lines describe what the
///    service does, in its order, on a clock, not a progress report.
///  * **A slow wait says why it may be slow.** The service sleeps when idle
///    and a cold start takes about 15 s (ADR-0024); from [coldAfter] on the
///    screen says so as a possibility, never as a fact it cannot know.
///
/// With Reduce Motion on, the sweep and the paws hold still and the lines
/// swap without a fade; the words still change, so the wait never looks stuck.
class ScanWaitView extends StatefulWidget {
  const ScanWaitView({super.key, required this.photo});

  final Uint8List photo;

  /// The status lines and when each one starts.
  static const steps = <(Duration, String)>[
    (Duration.zero, 'Looking for the dog…'),
    (Duration(milliseconds: 2500), 'Reading their face and coat…'),
    (Duration(seconds: 5), 'Comparing with dogs we know…'),
    (coldAfter, 'Still checking…'),
  ];

  /// When the cold-start note appears.
  static const coldAfter = Duration(seconds: 9);

  /// When the note admits it is taking longer than usual.
  static const slowAfter = Duration(seconds: 25);

  static const coldNote = 'Our matcher sleeps when nobody is scanning. '
      'Waking it can take 15 seconds or so.';
  static const slowNote = 'This is taking longer than usual. Thanks for '
      'waiting.';

  @override
  State<ScanWaitView> createState() => _ScanWaitViewState();
}

class _ScanWaitViewState extends State<ScanWaitView>
    with SingleTickerProviderStateMixin {
  static const _tick = Duration(milliseconds: 250);

  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  Timer? _clock;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    // Counted in ticks rather than read from a stopwatch, so a test's fake
    // clock drives it too.
    _clock = Timer.periodic(_tick, (_) {
      if (mounted) setState(() => _elapsed += _tick);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion
        ..stop()
        ..value = 0.5;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final theme = Theme.of(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final line = ScanWaitView.steps
        .lastWhere((step) => _elapsed >= step.$1)
        .$2;
    final note = _elapsed >= ScanWaitView.slowAfter
        ? ScanWaitView.slowNote
        : _elapsed >= ScanWaitView.coldAfter
            ? ScanWaitView.coldNote
            : null;

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                widget.photo,
                cacheWidth: decodeWidth(context),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                semanticLabel: 'The photo you just took',
                errorBuilder: (_, _, _) => ColoredBox(color: t.raised),
              ),
              // A light veil so the sweep reads on any photo.
              ColoredBox(color: t.paper.withValues(alpha: 0.18)),
              AnimatedBuilder(
                key: const Key('scan-sweep'),
                animation: _motion,
                builder: (context, _) => CustomPaint(
                  painter: _SweepPainter(
                    // Down and back up, once per cycle.
                    position: reduce ? null : _triangle(_motion.value),
                    color: t.highlighter,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.l, AppSpace.l, AppSpace.l, AppSpace.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: SizedBox(
                  height: 36,
                  child: AnimatedBuilder(
                    animation: _motion,
                    builder: (context, _) => CustomPaint(
                      size: const Size(double.infinity, 36),
                      painter: _PawTrailPainter(
                        phase: reduce ? null : _motion.value,
                        color: t.inkMuted,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.m),
              Semantics(
                liveRegion: true,
                child: AnimatedSwitcher(
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topLeft,
                    children: [...previous, ?current],
                  ),
                  child: Text(
                    line,
                    key: ValueKey(line),
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  note,
                  key: const Key('scan-wait-note'),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: t.inkMuted),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static double _triangle(double v) => v < 0.5 ? v * 2 : 2 - v * 2;
}

/// Viewfinder corners, plus (unless [position] is null) a highlighter band
/// crossing the photo with a crisp leading line.
class _SweepPainter extends CustomPainter {
  const _SweepPainter({required this.position, required this.color});

  final double? position;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = size.shortestSide * 0.08;
    final arm = size.shortestSide * 0.12;
    final corners = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;
    final r = Rect.fromLTRB(
        inset, inset, size.width - inset, size.height - inset);
    for (final (x, y, dx, dy) in [
      (r.left, r.top, 1.0, 1.0),
      (r.right, r.top, -1.0, 1.0),
      (r.left, r.bottom, 1.0, -1.0),
      (r.right, r.bottom, -1.0, -1.0),
    ]) {
      canvas
        ..drawLine(Offset(x, y), Offset(x + arm * dx, y), corners)
        ..drawLine(Offset(x, y), Offset(x, y + arm * dy), corners);
    }

    final p = position;
    if (p == null) return;
    final y = r.top + (r.height * p);
    const band = 46.0;
    final glow = Rect.fromLTRB(r.left, y - band, r.right, y);
    canvas
      ..drawRect(
        glow,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.35)],
          ).createShader(glow),
      )
      ..drawLine(
        Offset(r.left, y),
        Offset(r.right, y),
        Paint()
          ..color = color
          ..strokeWidth = 2,
      );
  }

  @override
  bool shouldRepaint(_SweepPainter old) =>
      old.position != position || old.color != color;
}

/// Five paw prints walking left to right, appearing one after another and
/// fading out together before the trail starts again. Still when [phase] is
/// null (Reduce Motion): all five, half strength.
class _PawTrailPainter extends CustomPainter {
  const _PawTrailPainter({required this.phase, required this.color});

  final double? phase;
  final Color color;

  static const _count = 5;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 34.0;
    for (var i = 0; i < _count; i++) {
      final opacity = switch (phase) {
        null => 0.5,
        final double v => (((v * 7) - i).clamp(0.0, 1.0)) *
            (v > 0.85 ? (1 - v) / 0.15 : 1.0),
      };
      if (opacity <= 0) continue;
      final up = i.isEven;
      _paw(
        canvas,
        Offset(10 + i * step, up ? 11 : 25),
        color.withValues(alpha: opacity * 0.9),
        // Each print turned a little toward the direction of travel.
        up ? 0.35 : 0.6,
      );
    }
  }

  void _paw(Canvas canvas, Offset c, Color color, double turn) {
    final paint = Paint()..color = color;
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(turn + math.pi / 2);
    canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, 3), width: 9, height: 8),
        paint);
    for (final (x, y) in [(-6.0, -3.0), (-2.2, -6.5), (2.2, -6.5), (6.0, -3.0)]) {
      canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: 3.6, height: 4.4),
          paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PawTrailPainter old) =>
      old.phase != phase || old.color != color;
}
