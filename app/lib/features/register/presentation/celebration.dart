import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/images/key_frame.dart';
import '../../../core/motion/haptics.dart';
import '../../../core/motion/springs.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
import '../../../core/widgets/key_photo_framer.dart' show FramedPhoto;
import '../../../core/widgets/notebook/notebook_paper.dart';
import '../../../core/widgets/notebook/pencil.dart';
import '../../../core/widgets/points_pop.dart';
import '../../../data/board/board_repository.dart';
import '../../../data/board/pack_board.dart';
import '../../auth/application/auth_controller.dart';
import '../../board/presentation/board_widgets.dart' show InitialDisc;
import '../../avatar/presentation/user_avatar.dart';

/// `ENTRY 7KQ2XD`: the first six characters of the dog's id, as the stamp
/// shows it.
String entryCode(String dogId) {
  final clean = dogId.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
  return clean.length <= 6 ? clean : clean.substring(0, 6);
}

/// The three rows the celebration shows: the one you passed (or the one
/// above you), you, the one below. [passed] is the person you went past with
/// this add, null when you didn't pass anyone.
typedef BoardStrip = ({
  List<({String uid, String name, int points})> rows,
  int rank,
  String? passed,
});

/// Where [uid] stands on this week's [rows] now, and who they passed with the
/// last [gained] points. Null when they aren't on the board.
BoardStrip? boardStripFor(
  List<BoardRow> rows, {
  required String uid,
  required String myName,
  required int gained,
  required String week,
}) {
  int pts(Score s) => s.value(BoardPeriod.week, BoardMetric.points, week);
  final ranked = namedRows([
    for (final r in rows)
      if (pts(r.score) > 0) r,
  ]);
  final i = ranked.indexWhere((r) => r.uid == uid);
  if (i < 0) return null;
  final mine = pts(ranked[i].score);
  final before = mine - gained;
  final above = i > 0 ? ranked[i - 1] : null;
  final below = i + 1 < ranked.length ? ranked[i + 1] : null;
  // You passed the one now just below you if they had more before this add.
  final passed = below != null && pts(below.score) >= before && gained > 0
      ? below
      : null;
  ({String uid, String name, int points}) row(BoardRow r) => (
        uid: r.uid,
        name: r.uid == uid ? myName : r.score.name!,
        points: pts(r.score),
      );
  return (
    rows: [
      if (above != null) row(above),
      row(ranked[i]),
      if (below != null) row(below),
    ],
    rank: i + 1,
    passed: passed?.uid,
  );
}

/// THE CELEBRATION (round 8, spec 3.6), after a dog is added: the key photo
/// drops onto the page, the entry stamp thumps in, the points fly into the
/// level bar, you move up the week's board, highlighter confetti. Stream B
/// pushes it as a full-screen modal and owns where the buttons go.
class CelebrationScreen extends ConsumerStatefulWidget {
  const CelebrationScreen({
    super.key,
    required this.dogId,
    required this.dogName,
    required this.keyPhoto,
    this.keyFrame,
    required this.onOpenDog,
    required this.onAddAnother,
    required this.onDone,
    this.points = 10,
    this.now,
  });

  final String dogId;
  final String dogName;
  final Uint8List keyPhoto;
  final KeyFrame? keyFrame;
  final VoidCallback onOpenDog;
  final VoidCallback onAddAnother;
  final VoidCallback onDone;

  /// What this add earned; 0 once the day's 20 adds are used ("Already
  /// counted").
  final int points;

  /// The clock, for tests.
  final DateTime Function()? now;

  @override
  ConsumerState<CelebrationScreen> createState() => _CelebrationScreenState();
}

class _CelebrationScreenState extends ConsumerState<CelebrationScreen>
    with TickerProviderStateMixin {
  /// The photo's drop: 0 above the page, 1 landed (the drop spring).
  late final AnimationController _drop =
      AnimationController.unbounded(vsync: this);

  /// The stamp's thump, 1.6 -> 1 in 120 ms.
  late final AnimationController _stamp = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 120));

  /// The level bar's fill, 600 ms ease-out.
  late final AnimationController _fill = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 600));

  /// The confetti, once, 1.2 s.
  late final AnimationController _confetti = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200));

  /// The whole page under Reduce Motion: one 150 ms fade.
  late final AnimationController _fade =
      AnimationController(vsync: this, duration: AppMotion.reducedFade);

  final _timers = <Timer>[];
  bool _started = false;
  bool _reduced = false;
  bool _swapped = false;
  BoardStrip? _strip;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _reduced = AppMotion.reduced(context);
    unawaited(_loadStrip());
    if (_reduced) {
      _drop.value = 1;
      _stamp.value = 1;
      _fill.value = 1;
      _swapped = true;
      unawaited(_fade.forward());
      Haptics.success();
      return;
    }
    unawaited(_drop.animateWith(
        SpringSimulation(AppSprings.drop.description, 0, 1, 0)));
    _after(280, Haptics.heavy);
    _after(350, () => unawaited(_stamp.forward(from: 0)));
    _after(700, () {
      unawaited(_fill.forward(from: 0));
      Haptics.success();
    });
    _after(1100, () {
      if (_strip?.passed != null) Haptics.light();
      setState(() => _swapped = true);
    });
    _after(450, () => unawaited(_confetti.forward(from: 0)));
  }

  void _after(int ms, VoidCallback run) {
    _timers.add(Timer(Duration(milliseconds: ms), () {
      if (mounted) run();
    }));
  }

  Future<void> _loadStrip() async {
    final week = weekKeyOf(_now);
    try {
      // Signed in long before this page; the first frame may still be loading.
      final user = await ref.read(authControllerProvider.future);
      final name = user?.name;
      if (user == null || name == null) return;
      final rows = await ref
          .read(boardRepositoryProvider)
          .top(BoardPeriod.week, BoardMetric.points, week: week);
      if (!mounted) return;
      setState(() => _strip = boardStripFor(rows,
          uid: user.uid, myName: name, gained: widget.points, week: week));
    } on Object {
      // The strip is a taste of the board; without it the page still works.
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _drop.dispose();
    _stamp.dispose();
    _fill.dispose();
    _confetti.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final user = ref.watch(currentUserProvider);
    final mine = user == null
        ? const Score()
        : ref.watch(myScoreProvider(user.uid)).value ?? const Score();
    final page = Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        actions: [
          TextButton(
            key: const Key('celebration-done'),
            onPressed: widget.onDone,
            child: const Text('Done'),
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
            children: [
              Center(child: _photo(t)),
              const SizedBox(height: AppSpace.l),
              Heading(Text(
                '${widget.dogName} is in the book',
                key: const Key('celebration-title'),
                textAlign: TextAlign.center,
                style: text.headlineMedium,
              )),
              const SizedBox(height: AppSpace.s),
              Center(child: _stampView(t, text)),
              const SizedBox(height: AppSpace.l),
              Center(
                child: PointsPop(
                  points: widget.points > 0 ? widget.points : null,
                  label: widget.points > 0 ? null : 'Already counted',
                  delay: _reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 600),
                  // The success haptic covers it (spec 3.6).
                  haptic: false,
                ),
              ),
              const SizedBox(height: AppSpace.m),
              _level(t, text, mine.points),
              if (_strip != null) ...[
                const SizedBox(height: AppSpace.l),
                _board(t, text, _strip!),
              ],
              const SizedBox(height: AppSpace.xl),
              FilledButton(
                key: const Key('celebration-open'),
                onPressed: widget.onOpenDog,
                child: Text('Open ${widget.dogName}’s page'),
              ),
              const SizedBox(height: AppSpace.s),
              OutlinedButton(
                key: const Key('celebration-add-another'),
                onPressed: widget.onAddAnother,
                child: const Text('Add another'),
              ),
            ],
          ),
          if (!_reduced)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  key: const Key('celebration-confetti'),
                  painter: _Confetti(
                    progress: _confetti,
                    colors: [t.highlighter, t.mint, t.tomato],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final paper = NotebookPaper(child: page);
    if (!_reduced) return paper;
    return FadeTransition(opacity: _fade, child: paper);
  }

  Widget _photo(SnoutTokens t) {
    const size = 220.0;
    return AnimatedBuilder(
      animation: _drop,
      builder: (context, child) {
        final v = _drop.value;
        // Falls from 60 pt above, turning from -8 deg to settle at -2 deg.
        return Opacity(
          opacity: (v * 2).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - v) * -60),
            child: Transform.rotate(
              angle: (-2 - (1 - v) * 6) * math.pi / 180,
              child: child,
            ),
          ),
        );
      },
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: t.raised,
              boxShadow: [
                BoxShadow(
                  color: t.ink.withValues(alpha: 0.18),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Semantics(
              image: true,
              label: 'Photo of ${widget.dogName}',
              // FramedPhoto decodes at the size it draws (stream B, G13).
              child: FramedPhoto(bytes: widget.keyPhoto, frame: widget.keyFrame),
            ),
          ),
          // The tape.
          Positioned(
            top: -10,
            child: Transform.rotate(
              angle: 3 * math.pi / 180,
              child: Container(
                width: 76,
                height: 22,
                color: t.highlighter.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stampView(SnoutTokens t, TextTheme text) => ScaleTransition(
        scale: Tween<double>(begin: 1.6, end: 1).animate(_stamp),
        child: FadeTransition(
          opacity: _stamp,
          // Stamped by hand: a doubled pencil box in tomato ink (R9-10).
          child: PencilBorder(
            key: const Key('celebration-stamp'),
            seed: 'stamp-${widget.dogId}',
            shape: PencilShape.rect,
            color: t.tomatoInk,
            width: 2,
            radius: 3,
            wobble: 0.06,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              'ENTRY ${entryCode(widget.dogId)}',
              style: text.labelMedium?.copyWith(
                  color: t.tomatoInk, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      );

  Widget _level(SnoutTokens t, TextTheme text, int points) {
    final level = levelFor(points);
    final next = nextLevel(points);
    final before = (points - widget.points).clamp(0, points);
    double share(int p) => next == null
        ? 1
        : ((p - level.from) / (next.from - level.from)).clamp(0.0, 1.0);
    final from = before < level.from ? 0.0 : share(before);
    final to = share(points);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(level.name.toUpperCase(), style: text.labelMedium),
            if (next != null)
              Text(next.name.toUpperCase(),
                  style: text.labelMedium?.copyWith(color: t.inkMuted)),
          ],
        ),
        const SizedBox(height: 6),
        AnimatedBuilder(
          animation: _fill,
          builder: (context, _) {
            final v = from +
                (to - from) * Curves.easeOut.transform(_fill.value);
            // A pencil loop with the highlighter filling it, like the
            // rank ladder (R9-10).
            return CustomPaint(
              key: const Key('celebration-level-bar'),
              foregroundPainter: PencilPainter(
                seed: 'level-bar',
                color: t.ink,
                shape: PencilShape.stadium,
                width: 1.4,
                radius: 7,
              ),
              child: SizedBox(
                height: 14,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      key: const Key('celebration-level-fill'),
                      widthFactor: v,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: t.highlighter,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Text(
          next == null
              ? 'TOP LEVEL'
              : '${next.from - points} TO ${next.name.toUpperCase()}',
          key: const Key('celebration-to-next'),
          textAlign: TextAlign.end,
          style: text.labelMedium?.copyWith(color: t.inkMuted),
        ),
      ],
    );
  }

  Widget _board(SnoutTokens t, TextTheme text, BoardStrip strip) {
    final uid = ref.read(currentUserProvider)?.uid;
    final rows = strip.rows;
    final me = rows.indexWhere((r) => r.uid == uid);
    // Before the swap, you sit where the one you passed is now.
    int slot(int i) {
      if (_swapped || strip.passed == null) return i;
      final passed = rows.indexWhere((r) => r.uid == strip.passed);
      if (i == me) return passed;
      if (i == passed) return me;
      return i;
    }

    final firstRank = strip.rank - me;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('#${strip.rank} THIS WEEK',
            key: const Key('celebration-rank'),
            style: text.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        // Names are never cut (R9-3): a long one wraps and its row grows.
        LayoutBuilder(builder: (context, box) {
          final heights = [
            for (final r in rows)
              _stripRowHeight(context, text, box.maxWidth,
                  name: r.name, points: r.points, you: r.uid == uid),
          ];
          // Which row sits in each slot, to stack the slots' heights.
          final inSlot = List<int>.filled(rows.length, 0);
          for (var i = 0; i < rows.length; i++) {
            inSlot[slot(i)] = i;
          }
          double top(int s) {
            var y = 0.0;
            for (var k = 0; k < s; k++) {
              y += heights[inSlot[k]];
            }
            return y;
          }

          return SizedBox(
            height: heights.fold<double>(0, (a, h) => a + h),
            child: Stack(
              children: [
                for (var i = 0; i < rows.length; i++)
                  AnimatedPositioned(
                    key: ValueKey('strip-${rows[i].uid}'),
                    duration:
                        AppMotion.durationOf(context, AppSprings.bouncy),
                    curve: AppMotion.curveOf(context, AppSprings.bouncy),
                    top: top(slot(i)),
                    left: 0,
                    right: 0,
                    height: heights[i],
                    child: _stripRow(t, text,
                        rank: firstRank + slot(i),
                        name: rows[i].name,
                        uid: rows[i].uid,
                        points: rows[i].points,
                        you: rows[i].uid == uid),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }

  static const _rowHeight = 48.0;

  /// The strip row's text styles, shared by the row and its measuring.
  static TextStyle? _nameStyle(TextTheme text, {required bool you}) =>
      text.bodyLarge
          ?.copyWith(fontWeight: you ? FontWeight.w600 : FontWeight.w400);

  /// A row is 48 pt, taller when its name wraps onto more lines.
  double _stripRowHeight(BuildContext context, TextTheme text, double width,
      {required String name, required int points, required bool you}) {
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    final pts = TextPainter(
      text: TextSpan(text: '$points PTS', style: text.labelMedium),
      textScaler: scaler,
      textDirection: dir,
    )..layout();
    // Padding, rank column, ringed face and the gap before the name; 2 pt
    // spare so a rounding difference never costs the name a line.
    final room = width - 2 * AppSpace.s - 32 - 34 - AppSpace.s - pts.width - 2;
    final label = TextPainter(
      text: TextSpan(text: name, style: _nameStyle(text, you: you)),
      textScaler: scaler,
      textDirection: dir,
    )..layout(maxWidth: math.max(1, room));
    final height = math.max(_rowHeight, label.height + 16);
    pts.dispose();
    label.dispose();
    return height;
  }

  Widget _stripRow(SnoutTokens t, TextTheme text,
      {required int rank,
      required String name,
      required String uid,
      required int points,
      required bool you}) {
    final ink = you ? t.onHighlighter : t.ink;
    // Your row is swiped with the highlighter, rough ends and all (R9-10).
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Text('#$rank',
                style: text.labelMedium?.copyWith(color: ink)),
          ),
          // A pencil ring round each face on the strip (R9-10).
          PencilBorder(
            key: Key('celebration-ring-$name'),
            seed: 'av-$name',
            shape: PencilShape.circle,
            color: you ? t.onHighlighter : t.inkMuted,
            width: 1.3,
            passes: 1,
            padding: const EdgeInsets.all(3),
            child: UserAvatar(
                uid: uid,
                size: 28,
                fallback: InitialDisc(name: name, size: 28, border: false)),
          ),
          const SizedBox(width: AppSpace.s),
          Expanded(
            child: Text(name,
                style: _nameStyle(text, you: you)?.copyWith(color: ink)),
          ),
          Text('$points PTS',
              style: text.labelMedium?.copyWith(color: ink)),
        ],
      ),
    );
    if (!you) return row;
    return PencilBand(
      key: const Key('celebration-me-band'),
      seed: 'me-row',
      color: t.highlighter,
      child: row,
    );
  }
}

/// 18 short highlighter strokes, thrown up and falling with spin, once.
class _Confetti extends CustomPainter {
  _Confetti({required this.progress, required this.colors})
      : super(repaint: progress);

  final Animation<double> progress;
  final List<Color> colors;

  static final _pieces = List.generate(18, (i) {
    final r = math.Random(i * 7919 + 13);
    return (
      x: r.nextDouble(),
      vx: (r.nextDouble() - 0.5) * 0.6,
      vy: -0.55 - r.nextDouble() * 0.45,
      spin: (r.nextDouble() - 0.5) * 14,
      angle: r.nextDouble() * math.pi,
      len: 10 + r.nextDouble() * 10,
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value;
    if (p <= 0 || p >= 1) return;
    final paint = Paint();
    for (var i = 0; i < _pieces.length; i++) {
      final c = _pieces[i];
      // Thrown up from a third of the way down, gravity pulls them through.
      final x = (c.x + c.vx * p) * size.width;
      final y = size.height * (0.32 + c.vy * p + 1.4 * p * p);
      final a = c.angle + c.spin * p;
      paint.color = colors[i % colors.length]
          .withValues(alpha: (1 - p * p).clamp(0.0, 1.0));
      // Each piece a short highlighter stroke with torn ends (R9-10).
      canvas
        ..save()
        ..translate(x, y)
        ..rotate(a)
        ..translate(-c.len / 2, -_thick / 2)
        ..drawPath(_bands[i], paint)
        ..restore();
    }
  }

  static const _thick = 5.0;

  static final _bands = [
    for (var i = 0; i < _pieces.length; i++)
      Pencil.band(Size(_pieces[i].len, _thick), seed: 'confetti-$i'),
  ];

  @override
  bool shouldRepaint(_Confetti old) => false;
}
