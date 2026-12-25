import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/theme/snout_tokens.dart';

void main() {
  for (final (name, build, t) in [
    ('light', buildLightTheme, SnoutTokens.light),
    ('dark', buildDarkTheme, SnoutTokens.dark),
  ]) {
    testWidgets('a chip\'s label has its colour and font in $name mode',
        (tester) async {
      final theme = build();
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(children: [
            const Chip(label: Text('Friendly')),
            FilterChip(
                label: const Text('Shy'), selected: true, onSelected: (_) {}),
            FilterChip(
                label: const Text('Playful'),
                selected: false,
                onSelected: (_) {}),
          ]),
        ),
      ));
      TextStyle style(String label) => tester
          .renderObject<RenderParagraph>(find.text(label))
          .text
          .style!;
      expect(style('Friendly').color, t.ink);
      expect(style('Shy').color, t.onInk);
      expect(style('Playful').color, t.ink);
      expect(style('Friendly').fontFamily, theme.textTheme.labelLarge!.fontFamily);
    });
  }
}
