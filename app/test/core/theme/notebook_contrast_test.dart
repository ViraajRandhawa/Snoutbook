import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/snout_tokens.dart';

/// WCAG 2.x relative luminance and contrast ratio.
double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  // Every text-on-surface pair in the design, asserted in both modes.
  // WCAG AA for body text is 4.5:1.
  void expectAA(SnoutTokens t) {
    final pairs = <String, (Color, Color)>{
      'ink on paper': (t.ink, t.paper),
      'ink on raised': (t.ink, t.raised),
      'inkMuted on paper': (t.inkMuted, t.paper),
      'inkMuted on raised': (t.inkMuted, t.raised),
      'tomatoInk on paper': (t.tomatoInk, t.paper),
      'tomatoInk on raised': (t.tomatoInk, t.raised),
      'mintInk on paper': (t.mintInk, t.paper),
      'mintInk on raised': (t.mintInk, t.raised),
      'highlighterInk on paper': (t.highlighterInk, t.paper),
      'highlighterInk on raised': (t.highlighterInk, t.raised),
      'onHighlighter on tomato': (t.onHighlighter, t.tomato),
      'onHighlighter on mint': (t.onHighlighter, t.mint),
      'onInk on ink (primary button)': (t.onInk, t.ink),
      'onHighlighter on highlighter': (t.onHighlighter, t.highlighter),
      'ink on marker': (t.ink, t.marker),
      'ink on skeleton/shimmer': (t.ink, t.shimmer),
    };
    for (final entry in pairs.entries) {
      final (fg, bg) = entry.value;
      final ratio = _contrast(fg, bg);
      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason:
            '${t.brightness.name}: ${entry.key} is ${ratio.toStringAsFixed(2)}:1',
      );
    }
  }

  test('light (day page) text pairs meet WCAG AA 4.5:1', () {
    expectAA(SnoutTokens.light);
  });

  test('dark (night page) text pairs meet WCAG AA 4.5:1', () {
    expectAA(SnoutTokens.dark);
  });

  test('camera ink meets AA on a black camera frame', () {
    // The viewfinder marks and hint text sit over the live camera feed; the
    // worst case assumed is black.
    expect(
      _contrast(SnoutTokens.light.camInk, const Color(0xFF000000)),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('the highlighter always carries light-mode ink, in both modes', () {
    expect(SnoutTokens.light.onHighlighter, SnoutTokens.dark.onHighlighter);
    expect(SnoutTokens.dark.onHighlighter, const Color(0xFF1E2944));
  });

  test('the three highlighters match the round 8 palette (spec §5)', () {
    for (final t in [SnoutTokens.light, SnoutTokens.dark]) {
      expect(t.highlighter, const Color(0xFFF5C542));
      expect(t.tomato, const Color(0xFFFF8476));
      expect(t.mint, const Color(0xFF7BE695));
    }
    expect(SnoutTokens.light.tomatoInk, const Color(0xFFC51F1C));
    expect(SnoutTokens.light.mintInk, const Color(0xFF03762D));
    expect(SnoutTokens.light.highlighterInk, const Color(0xFF7D6004));
    // On the night page the fills double as text colours.
    expect(SnoutTokens.dark.tomatoInk, SnoutTokens.dark.tomato);
    expect(SnoutTokens.dark.mintInk, SnoutTokens.dark.mint);
    expect(SnoutTokens.dark.highlighterInk, SnoutTokens.dark.highlighter);
    // The round 1-7 names still resolve, to the new inks.
    expect(SnoutTokens.light.redPencil, SnoutTokens.light.tomatoInk);
    expect(SnoutTokens.dark.greenInk, SnoutTokens.dark.mintInk);
  });

  test('tokens lerp between modes without dropping the new colours', () {
    final mid = SnoutTokens.light.lerp(SnoutTokens.dark, 1);
    expect(mid.tomatoInk, SnoutTokens.dark.tomatoInk);
    expect(mid.mint, SnoutTokens.dark.mint);
    expect(SnoutTokens.light.copyWith().highlighterInk,
        SnoutTokens.light.highlighterInk);
  });

  test('SnoutTokens.of picks the pair for the brightness', () {
    expect(SnoutTokens.of(Brightness.light).paper, SnoutTokens.light.paper);
    expect(SnoutTokens.of(Brightness.dark).paper, SnoutTokens.dark.paper);
  });

  testWidgets('menu dots and status icons follow the phone to dark while open',
      (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Scaffold(
        appBar: AppBar(title: const Text('My dogs')),
        body: Center(
          child: PopupMenuButton<int>(itemBuilder: (_) => const []),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
        SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
        SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light);
    final dots = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.byType(PopupMenuButton<int>),
        matching: find.byType(RichText)));
    expect(_contrast(dots.text.style!.color!, SnoutTokens.dark.paper),
        greaterThan(4.5));
  });
}
