import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../motion/springs.dart';

/// A number that counts up to [value] in 500 ms (spec 3.7), then, with
/// [pop], bumps once on the bouncy spring. Under Reduce Motion it shows the
/// number at once. [onDone] runs when the count has landed.
class CountUp extends StatefulWidget {
  const CountUp({
    super.key,
    required this.value,
    this.suffix = '',
    this.style,
    this.delay = Duration.zero,
    this.pop = false,
    this.onDone,
  });

  final int value;
  final String suffix;
  final TextStyle? style;
  final Duration delay;
  final bool pop;
  final VoidCallback? onDone;

  static const duration = Duration(milliseconds: 500);

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with TickerProviderStateMixin {
  late final AnimationController _count =
      AnimationController(vsync: this, duration: CountUp.duration);
  late final AnimationController _pop =
      AnimationController.unbounded(vsync: this, value: 1);
  int _from = 0;
  Timer? _timer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppMotion.reduced(context)) {
      _count.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDone?.call();
      });
      return;
    }
    _timer = Timer(widget.delay, _run);
  }

  @override
  void didUpdateWidget(CountUp old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    _from = _shown(old.value);
    if (AppMotion.reduced(context)) {
      _count.value = 1;
      return;
    }
    _timer?.cancel();
    _run();
  }

  Future<void> _run() async {
    if (!mounted) return;
    await _count.forward(from: 0).orCancel.catchError((Object _) {});
    if (!mounted) return;
    widget.onDone?.call();
    if (widget.pop) {
      unawaited(_pop.animateWith(
          SpringSimulation(AppSprings.bouncy.description, 1, 1, 3)));
    }
  }

  int _shown(int target) => (_from +
          (target - _from) * Curves.easeOutCubic.transform(_count.value))
      .round();

  @override
  void dispose() {
    _timer?.cancel();
    _count.dispose();
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${widget.value}${widget.suffix}',
        excludeSemantics: true,
        child: AnimatedBuilder(
          animation: Listenable.merge([_count, _pop]),
          builder: (context, _) => Transform.scale(
            scale: _pop.value,
            child: Text(
              '${_shown(widget.value)}${widget.suffix}',
              style: (widget.style ?? const TextStyle()).copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
}
