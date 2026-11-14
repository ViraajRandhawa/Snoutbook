import 'package:flutter/material.dart';

import '../theme/snout_tokens.dart';

/// A placeholder bar that shimmers while content loads. Loading states use
/// these instead of spinners (Vortex, 2026-11-14): the screen keeps the shape
/// of what is coming, so nothing jumps when it lands.
///
/// Still, with no sweep, when the OS asks for reduced motion.
class SkeletonBlock extends StatefulWidget {
  const SkeletonBlock({
    this.width,
    this.height = 14,
    this.radius,
    super.key,
  });

  /// Null takes whatever width the parent gives.
  final double? width;
  final double height;

  /// Null uses the theme's skeleton radius.
  final double? radius;

  @override
  State<SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<SkeletonBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool? _reduced;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced == _reduced) return;
    _reduced = reduced;
    if (reduced) {
      _sweep.stop();
      _sweep.value = 0.5;
    } else {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.snout;
    return AnimatedBuilder(
      animation: _sweep,
      builder: (context, _) {
        // The highlight travels from one edge of the bar to the other.
        final x = _sweep.value * 2 - 1;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius:
                BorderRadius.circular(widget.radius ?? tokens.skeletonRadius),
            gradient: LinearGradient(
              begin: Alignment(x - 1, 0),
              end: Alignment(x + 1, 0),
              colors: [
                tokens.skeletonBase,
                tokens.skeletonHighlight,
                tokens.skeletonBase,
              ],
            ),
          ),
          child: SizedBox(
            width: widget.width ?? double.infinity,
            height: widget.height,
          ),
        );
      },
    );
  }
}
