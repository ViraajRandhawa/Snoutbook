import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/decode_width.dart';
import '../../../core/widgets/notebook/notebook_objects.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../application/area_round.dart' show kAiMatching;

/// The wait while a scan is checked (Vortex, 2026-11-16: "cover that with
/// something captivating so we can make the app feel not stuck").
///
/// The photo you just took stays taped up, untouched; under it a pencil ring
/// turns as one drawn piece and ONE status line changes over time (round 8,
/// S6: no paragraphs under it). The lines already shown stay below as a short
/// checklist, each with a pencil tick (R9-10, the hand-drawn pass). Two
/// honesty rules hold it together:
///  * **No progress numbers.** The app cannot know how far along the service
///    is, so nothing here counts up or fills. The lines describe what the
///    service does, in its order, on a clock, not a progress report; a tick
///    means "said", the checklist never counts or fills toward an end.
///  * **A slow wait says why it may be slow.** The service sleeps when idle
///    and a cold start takes about 15 s (ADR-0024). A warm scan is back well
///    inside [coldAfter], so with AI matching on ([kAiMatching]) a wait that
///    reaches it reads "Waking up the matcher…". In round 7 (no matching)
///    there is no cold line. Past [slowAfter] either one admits it is taking
///    longer.
///
/// With Reduce Motion on, the ring holds still and the lines swap without a
/// fade; the words still change, so the wait never looks stuck.
class ScanWaitView extends StatefulWidget {
  const ScanWaitView({super.key, required this.photo});

  final Uint8List photo;

  /// The status lines and when each one starts: what this build really does
  /// while it waits (L8). Round 7 matches nothing; it finds the dogs around.
  static const steps = kAiMatching ? _matching : _round7;

  static const _round7 = <(Duration, String)>[
    (Duration.zero, 'Looking for the dog…'),
    (Duration(seconds: 2), 'Finding the dogs around here…'),
    (Duration(seconds: 10), 'Still checking…'),
    (slowAfter, slowLine),
  ];

  static const _matching = <(Duration, String)>[
    (Duration.zero, 'Looking for the dog…'),
    (Duration(seconds: 2), 'Reading their face and coat…'),
    (coldAfter, coldLine),
    (Duration(seconds: 10), 'Comparing with dogs we know…'),
    (Duration(seconds: 16), 'Still checking…'),
    (slowAfter, slowLine),
  ];

  /// When the line says the matcher may be asleep.
  static const coldAfter = Duration(seconds: 4);

  /// When the line admits it is taking longer than usual.
  static const slowAfter = Duration(seconds: 25);

  static const coldLine = 'Waking up the matcher…';
  static const slowLine = 'Taking longer than usual…';

  /// The lines that tick off once passed. "Still checking…" and [slowLine]
  /// are about the wait, not steps, so they never get a tick.
  static const _ticked = kAiMatching ? 4 : 2;

  @override
  State<ScanWaitView> createState() => _ScanWaitViewState();
}

class _ScanWaitViewState extends State<ScanWaitView>
    with SingleTickerProviderStateMixin {
  static const _tick = Duration(milliseconds: 250);

  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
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
        ..value = 0;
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

    final now = ScanWaitView.steps.indexWhere((step) => step.$2 == line);
    final done = [
      for (var i = 0; i < math.min(now, ScanWaitView._ticked); i++) ScanWaitView.steps[i].$2,
    ];
    final mono = theme.textTheme.labelSmall ?? const TextStyle();

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.l),
      children: [
        Center(
          child: TapedPhoto(
            padding: const EdgeInsets.only(top: AppSpace.s),
            photo: Image.memory(
              widget.photo,
              width: 230,
              height: 270,
              cacheWidth: decodeWidth(context, 230),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              semanticLabel: 'The photo you just took',
              errorBuilder: (_, _, _) => ColoredBox(
                color: t.raised,
                child: const SizedBox(width: 230, height: 270),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.xl),
        Center(
          child: ExcludeSemantics(
            child: RotationTransition(
              key: const Key('scan-ring'),
              turns: _motion,
              child: CustomPaint(
                size: const Size.square(44),
                painter: _WaitRingPainter(track: t.rule, ink: t.ink),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.s),
        Semantics(
          liveRegion: true,
          child: AnimatedSwitcher(
            duration: reduce ? Duration.zero : const Duration(milliseconds: 300),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: Text(
              line,
              key: ValueKey(line),
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(fontSize: 22, height: 28 / 22),
            ),
          ),
        ),
        const SizedBox(height: AppSpace.m),
        // What was said so far, ticked (Reduce Motion or not).
        ExcludeSemantics(
          child: Center(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final said in done)
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 28),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CustomPaint(
                          size: const Size.square(16),
                          painter: _TickPainter(color: t.ink, seed: said),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            said.replaceAll('…', '').toUpperCase(),
                            style: mono.copyWith(color: t.inkMuted, letterSpacing: 1.2),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The wait ring: a faint pencil circle and, over it, a pencil arc of about a
/// third of a turn that the page turns as one piece. Seeded, so the strokes
/// themselves never change.
class _WaitRingPainter extends CustomPainter {
  const _WaitRingPainter({required this.track, required this.ink});

  final Color track;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: 18);
    Paint pen(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Pencil.outline(Pencil.shapePath(PencilShape.circle, rect), seed: 'wait-track'),
      pen(track, 1.6),
    );
    final arc = Path()..addArc(rect, -1.6, 2.1);
    canvas
      ..drawPath(Pencil.outline(arc, seed: 'wait-ring', wobble: 0.04), pen(ink, 2.6))
      ..drawPath(
        Pencil.outline(arc, seed: 'wait-ring-2', wobble: 0.06).shift(const Offset(0.6, -0.5)),
        pen(ink.withValues(alpha: ink.a * 0.6), 1),
      );
  }

  @override
  bool shouldRepaint(_WaitRingPainter old) => old.track != track || old.ink != ink;
}

/// A pencil tick on a 24 grid scaled to the box, the same for one [seed].
class _TickPainter extends CustomPainter {
  const _TickPainter({required this.color, required this.seed});

  final Color color;
  final String seed;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(Pencil.line(const Offset(4, 12.5) * k, const Offset(9.3, 18.6) * k, seed: '$seed/a', jitter: 0.4), paint)
      ..drawPath(Pencil.line(const Offset(9.3, 18.6) * k, const Offset(20.5, 4.6) * k, seed: '$seed/b', jitter: 0.5), paint);
  }

  @override
  bool shouldRepaint(_TickPainter old) => old.color != color || old.seed != seed;
}
