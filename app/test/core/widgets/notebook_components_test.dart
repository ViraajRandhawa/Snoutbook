import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/notebook_message.dart';
import 'package:pawid/core/widgets/notebook/notebook_objects.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/core/widgets/skeleton.dart';
import 'package:pawid/features/shell/presentation/shell_menu.dart';

/// Pumps [child] inside a Scaffold in the given mode and text scale. Overflow
/// is reported as a test failure by flutter_test, so a clean pump is the
/// no-overflow check.
Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: mode,
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: NotebookPaper(child: app!),
    ),
    home: Scaffold(body: child),
  ));
  // Skeletons loop forever, so settle a fixed number of frames instead.
  await tester.pump(const Duration(milliseconds: 400));
}

const _modes = <(String, ThemeMode)>[
  ('light', ThemeMode.light),
  ('dark', ThemeMode.dark),
];

void main() {
  for (final (name, mode) in _modes) {
    group('notebook look, $name', () {
      testWidgets('bottom menu draws, with the active tab labelled',
          (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: mode,
          home: Scaffold(
            body: const SizedBox.shrink(),
            bottomNavigationBar: ShellMenu(
              currentIndex: 1,
              onSelect: (_) {},
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('SCAN'), findsOneWidget);
        expect(find.text('NEAR YOU'), findsOneWidget);
        expect(find.text('MY DOGS'), findsOneWidget);
        expect(find.text('ADD DOG'), findsOneWidget);
        expect(find.text('YOU'), findsOneWidget);
      });

      testWidgets('menu holds at 1.5x Dynamic Type', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: mode,
          builder: (context, app) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: app!,
          ),
          home: Scaffold(
            body: const SizedBox.shrink(),
            bottomNavigationBar: ShellMenu(
              currentIndex: 0,
              onSelect: (_) {},
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('SCAN'), findsOneWidget);
      });

      testWidgets('a skeleton block draws in both modes', (tester) async {
        await _pump(
          tester,
          const SkeletonBlock(width: 200, height: 40),
          mode: mode,
        );
        expect(find.byType(SkeletonBlock), findsOneWidget);
      });

      testWidgets('empty state note and error state draw', (tester) async {
        await _pump(
          tester,
          const NotebookMessage(
            title: 'No dogs yet.',
            subtitle: 'Dogs you register will show up here.',
          ),
          mode: mode,
          textScale: 1.5,
        );
        expect(find.text('No dogs yet.'), findsOneWidget);

        await _pump(
          tester,
          const NotebookMessage(
            error: true,
            title: 'Sorry, we couldn’t load your dogs',
            subtitle: 'Check your connection and try again.',
          ),
          mode: mode,
          textScale: 1.5,
        );
        expect(find.text('Sorry, we couldn’t load your dogs'), findsOneWidget);
      });

      testWidgets('ledger, journal line, entry line and ID tag hold at 1.5x',
          (tester) async {
        await _pump(
          tester,
          ListView(
            children: [
              const EntryLine(parts: ['Entry', 'SB-7K2', 'since JUN 2025']),
              const IdTag('SB-7K2-Q9M'),
              const SizedBox(height: 12),
              const Ledger(rows: [
                ('Sex', Text('Female')),
                ('Age', Text('Adult')),
                ('Area', Text('A long area name that wraps onto a second line')),
              ]),
              const JournalLine(
                stamp: '14 Nov · 09:12 · Riya',
                child: Text('He waits outside the bakery most mornings.'),
              ),
            ],
          ),
          mode: mode,
          textScale: 1.5,
        );
        // The ID tag shows the short form only (dogIdShort).
        expect(find.text('SB-7K2'), findsOneWidget);
        expect(find.text('SB-7K2-Q9M'), findsNothing);
        expect(find.text('SEX'), findsOneWidget);
        expect(find.text('14 NOV · 09:12 · RIYA'), findsOneWidget);
      });

      testWidgets('taped photo draws its mount and tape', (tester) async {
        await _pump(
          tester,
          const TapedPhoto(
            photo: SizedBox(width: 160, height: 160),
          ),
          mode: mode,
        );
        expect(find.byType(TapedPhoto), findsOneWidget);
      });
    });
  }
}
