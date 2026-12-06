import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/snout_tokens.dart';

/// A strip of highlighter tape, turned a little (round 9 mockups). With a
/// [label] it is a taped mono tag, "TOP DOG" or "YOU"; without one, a plain
/// strip holding a card down at [width] × [height].
class Tape extends StatelessWidget {
  const Tape({
    super.key,
    this.label,
    this.width,
    this.height = 20,
    this.degrees = -4,
  });

  final String? label;
  final double? width;

  /// The strip's height, or a tag's least height (it grows with the text).
  final double height;
  final double degrees;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = label;
    return Transform.rotate(
      angle: degrees * math.pi / 180,
      child: text == null
          ? SizedBox(
              width: width,
              height: height,
              child: ColoredBox(color: t.tape),
            )
          : Container(
              width: width,
              constraints: BoxConstraints(minHeight: height),
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 2),
              alignment: Alignment.center,
              color: t.tape,
              child: Text(
                text,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: t.ink,
                      letterSpacing: 1.5,
                    ),
              ),
            ),
    );
  }
}
