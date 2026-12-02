import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/core/env/app_env.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/board/pack_board.dart';
import 'package:pawid/features/board/application/area_dogs.dart';
import 'package:pawid/features/board/presentation/pack_board_section.dart';

import 'fakes/fake_board_repository.dart';

// Saturday 21 Nov 2026, 12:00 in India: week 2026-W47 (as the service's tests).
final _now = DateTime.utc(2026, 11, 21, 6, 30);
const _week = '2026-W47';

Score _s({
  int points = 0,
  int met = 0,
  int added = 0,
  String week = _week,
  int? weekPoints,
  String? name,
}) =>
    Score(
      points: points,
      met: met,
      added: added,
      weekKey: week,
      weekPoints: weekPoints ?? points,
      weekMet: met,
      weekAdded: added,
      name: name,
    );

class _StubAuth implements AuthRepository {
  @override
  Future<String?> idToken({bool forceRefresh = false}) async => 'token';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Widget _app(
  FakeBoardRepository board, {
  http.Client? client,
  double textScale = 1.0,
  List<String>? areaIds,
}) =>
    ProviderScope(
      overrides: [
        boardRepositoryProvider.overrideWithValue(board),
        areaDogIdsProvider.overrideWith((_) async => areaIds),
        aiClientProvider.overrideWithValue(AiClient(
          client ?? MockClient((_) async => throw Exception('no network')),
          const EnvConfig(env: AppEnv.dev, aiBaseUrl: 'https://ai.example'),
          _StubAuth(),
        )),
      ],
      child: MaterialApp(
        theme: buildDarkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [PackBoardSection(uid: 'me', now: () => _now)],
          ),
        ),
      ),
    );

final _board = FakeBoardRepository(
  mine: _s(points: 312, met: 23, added: 6, weekPoints: 74),
  rows: [
    BoardRow(uid: 'asha', score: _s(points: 128, met: 9, name: 'Asha')),
    BoardRow(uid: 'me', score: _s(points: 312, met: 23, added: 6, weekPoints: 74)),
    BoardRow(uid: 'shy', score: _s(points: 40, met: 30)),
    BoardRow(uid: 'old', score: _s(points: 900, week: '2026-W40')),
  ],
);

void main() {
  group('weeks and levels', () {
    test('a week runs Monday to Sunday in India, like the service', () {
      expect(weekKeyOf(_now), _week);
      expect(weekKeyOf(DateTime.utc(2026, 11, 22, 18, 29)), _week); // Sun 23:59
      expect(weekKeyOf(DateTime.utc(2026, 11, 22, 18, 31)), '2026-W48'); // Mon
      // ISO years: 1 Jan 2027 is a Friday, so it still belongs to 2026-W53.
      expect(weekKeyOf(DateTime.utc(2027, 1, 1, 6)), '2026-W53');
      expect(weekKeyOf(DateTime.utc(2027, 1, 4, 6)), '2027-W01');
    });

    test('levels and what the next one needs', () {
      expect(levelFor(0).name, 'Pup');
      expect(levelFor(49).name, 'Pup');
      expect(levelFor(50).name, 'Sniffer');
      expect(levelFor(312).name, 'Tracker');
      expect(nextLevel(312)?.name, 'Ranger');
      expect(levelFor(5000).name, 'Pack leader');
      expect(nextLevel(1000), isNull);
    });

    test('an earlier week’s numbers read as nothing this week', () {
      final s = _s(points: 900, week: '2026-W40');
      expect(s.value(BoardPeriod.week, BoardMetric.points, _week), 0);
      expect(s.value(BoardPeriod.allTime, BoardMetric.points, _week), 900);
    });

    test('a score reads its name only when there is one', () {
      final s = Score.fromMap({'points': 5, 'name': '  '});
      expect(s.name, isNull);
      expect(s.points, 5);
      expect(s.hadHiddenName, isFalse);
      expect(Score.fromMap({'hadHiddenName': true}).hadHiddenName, isTrue);
    });
  });

  group('the pack board on You', () {
    testWidgets('your card: level, points and what the next level needs',
        (tester) async {
      await tester.pumpWidget(_app(_board));
      await tester.pumpAndSettle();
      expect(find.text('LEVEL 3'), findsOneWidget);
      expect(find.text('TRACKER'), findsOneWidget);
      expect(find.text('312 points'), findsOneWidget);
      expect(find.text('23 dogs met · 6 added · 88 to Ranger'), findsOneWidget);
    });

    testWidgets('this week by points is the default, a score without a name',
        (tester) async {
      await tester.pumpWidget(_app(_board));
      await tester.pumpAndSettle();
      expect(_board.queries.first, (BoardPeriod.week, BoardMetric.points, _week));
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('128 PTS'), findsOneWidget);
      expect(find.text('TOP DOG'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('74 PTS'), findsOneWidget);
      expect(find.text('Someone'), findsOneWidget);
      expect(find.byType(Switch), findsNothing); // no hide-my-name option
      // Last written weeks ago: not on this week's board.
      expect(find.text('900 PTS'), findsNothing);
      expect(
        find.text('Resets Monday. Only dogs that are still on Snoutbook count.'),
        findsOneWidget,
      );
    });

    testWidgets('all time and dogs met', (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await tester.pumpWidget(_app(board));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ALL TIME'));
      await tester.pumpAndSettle();
      expect(find.text('900 PTS'), findsOneWidget);
      await tester.tap(find.text('DOGS MET'));
      await tester.pumpAndSettle();
      expect(board.queries.last, (BoardPeriod.allTime, BoardMetric.met, _week));
      expect(find.text('30 MET'), findsOneWidget);
      expect(find.textContaining('Resets Monday'), findsNothing);
    });

    testWidgets('an empty board says how to get on it', (tester) async {
      await tester.pumpWidget(_app(FakeBoardRepository()));
      await tester.pumpAndSettle();
      expect(find.text('PUP'), findsOneWidget);
      expect(find.text('0 points'), findsOneWidget);
      expect(find.textContaining('Nobody’s on the board yet this week'),
          findsOneWidget);
    });


    testWidgets('fits at 1.5x text', (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(360 * 3, 1800 * 3);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(_board, textScale: 1.5));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('TRACKER'), findsOneWidget);
    });
  });

  group('the dog board (round 7)', () {
    const thisWeek = _week;
    final dogs = [
      const DogScore(dogId: 'bruno', name: 'Bruno', scans: 40, weekKey: thisWeek, weekScans: 3),
      const DogScore(dogId: 'kalu', name: 'Kalu', scans: 90, weekKey: '2026-W01', weekScans: 9),
      const DogScore(dogId: 'moti', name: 'Moti', scans: 12, weekKey: thisWeek, weekScans: 5),
    ];

    test('ranks by the period, an old week reads as nothing', () {
      expect([for (final d in rankDogs(dogs, BoardPeriod.week, thisWeek)) d.dogId],
          ['moti', 'bruno']);
      expect([for (final d in rankDogs(dogs, BoardPeriod.allTime, thisWeek)) d.dogId],
          ['kalu', 'bruno', 'moti']);
      expect(DogScore.fromMap('x', {'scans': 2, 'name': ' '}).name, isNull);
    });

    testWidgets('Dogs, near you: only the area’s dogs, by name and scans',
        (tester) async {
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await tester.pumpWidget(_app(board, areaIds: ['bruno', 'kalu']));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dogs'));
      await tester.pumpAndSettle();
      // A record holding a List compares the List by identity: check each part.
      final (period, week, ids) = board.dogQueries.single;
      expect((period, week), (BoardPeriod.week, thisWeek));
      expect(ids, ['bruno', 'kalu']);
      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('3 SCANS'), findsOneWidget);
      expect(find.text('Moti'), findsNothing);
      expect(find.text('Kalu'), findsNothing); // its week is over

      await tester.tap(find.text('EVERYWHERE'));
      await tester.pumpAndSettle();
      expect(board.dogQueries.last, (BoardPeriod.week, thisWeek, null));
      expect(find.text('Moti'), findsOneWidget);

      await tester.tap(find.text('ALL TIME'));
      await tester.pumpAndSettle();
      expect(find.text('90 SCANS'), findsOneWidget);
    });

    testWidgets('near you without a location says how to get one',
        (tester) async {
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await tester.pumpWidget(_app(board));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dogs'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Turn on location'), findsOneWidget);
      expect(board.dogQueries, isEmpty);
    });
  });
}
