import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/motion/springs.dart';

void main() {
  test('stiffness follows (2π/R)² for every spring in spec §4', () {
    // The table's rounded stiffness column.
    const expected = {
      'snappy': 632,
      'quick': 439,
      'smooth': 247,
      'hero': 195,
      'bouncy': 131,
      'drop': 158,
    };
    for (final s in AppSprings.all) {
      expect(s.stiffness.round(), expected[s.name], reason: s.toString());
      expect(s.description.mass, 1);
    }
  });

  test('curves start at 0, end at 1 and settle before their duration', () {
    for (final s in AppSprings.all) {
      final c = s.curve;
      expect(c.transform(0), 0);
      expect(c.transform(1), 1);
      // Within 2 % of the target over the last tenth of the run.
      for (var t = 0.9; t < 1; t += 0.01) {
        expect((c.transform(t) - 1).abs(), lessThan(0.02), reason: '$s at $t');
      }
      expect(s.duration, greaterThan(const Duration(milliseconds: 150)));
      expect(s.duration, lessThan(const Duration(milliseconds: 1500)));
    }
  });

  test('bouncier springs overshoot, the stiff ones barely', () {
    double peak(AppSpring s) {
      var m = 0.0;
      for (var t = 0.0; t <= 1; t += 0.005) {
        final v = s.curve.transform(t);
        if (v > m) m = v;
      }
      return m;
    }

    expect(peak(AppSprings.drop), greaterThan(1.04));
    expect(peak(AppSprings.bouncy), greaterThan(1.03));
    expect(peak(AppSprings.smooth), lessThan(1.01));
  });

  testWidgets('Reduce Motion swaps a spring for a 150 ms fade', (tester) async {
    late Duration plain;
    late Duration reduced;
    late Curve reducedCurve;
    await tester.pumpWidget(Builder(builder: (context) {
      plain = AppMotion.durationOf(context, AppSprings.bouncy);
      return MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(builder: (inner) {
          reduced = AppMotion.durationOf(inner, AppSprings.bouncy);
          reducedCurve = AppMotion.curveOf(inner, AppSprings.bouncy);
          return const SizedBox();
        }),
      );
    }));
    expect(plain, AppSprings.bouncy.duration);
    expect(reduced, AppMotion.reducedFade);
    expect(reducedCurve, Curves.easeOut);
  });
}
