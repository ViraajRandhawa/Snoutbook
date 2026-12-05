import 'dart:async';

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../motion/springs.dart';

/// A child that arrives after [delay]: [Entrance.scale] grows from nothing on
/// a spring (the board's dials, spec 3.7), [Entrance.rise] fades in while
/// rising [rise] points (rows, 20 ms apart). Under Reduce Motion both are a
/// 150 ms fade with no movement (G15).
class Entrance extends StatefulWidget {
  const Entrance.scale({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.spring = AppSprings.bouncy,
  }) : rise = null;

  const Entrance.rise({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.spring = AppSprings.smooth,
    double this.rise = 8,
  });

  final Widget child;
  final Duration delay;
  final AppSpring spring;

  /// Points to rise; null for a scale entrance.
  final double? rise;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this);
  Timer? _timer;
  bool _reduced = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.reduced(context);
    if (_started) return;
    _started = true;
    if (widget.delay == Duration.zero) {
      _start();
    } else {
      _timer = Timer(widget.delay, _start);
    }
  }

  void _start() {
    if (!mounted) return;
    if (_reduced) {
      unawaited(_c.animateTo(1,
          duration: AppMotion.reducedFade, curve: Curves.easeOut));
    } else {
      unawaited(_c.animateWith(
          SpringSimulation(widget.spring.description, 0, 1, 0)));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final v = _c.value;
          // Fully opaque by the time a spring first reaches its target.
          final opacity = (_reduced ? v : v * 1.6).clamp(0.0, 1.0);
          Widget out = Opacity(opacity: opacity, child: child);
          if (_reduced) return out;
          final rise = widget.rise;
          out = rise == null
              ? Transform.scale(scale: v.clamp(0.0, 2.0), child: out)
              : Transform.translate(offset: Offset(0, (1 - v) * rise), child: out);
          return out;
        },
      );
}
