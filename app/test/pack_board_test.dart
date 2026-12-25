import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/widgets/large_title_scaffold.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/board/pack_board.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/data/map/map_pin_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/data/users/username_repository.dart';
import 'package:pawid/features/board/application/area_dogs.dart';
import 'package:pawid/features/board/presentation/rank_ladder.dart';
import 'package:pawid/features/board/presentation/you_screen.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;
import 'package:pawid/features/map/application/dog_walk.dart' show WalkPoint;
import 'package:pawid/features/map/application/my_position.dart';
import 'package:pawid/features/shell/application/display_name.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart'
    show ShellTab, ShellTabScope;
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/dead_buttons.dart';
import 'fakes/fake_board_repository.dart';
import 'fakes/fake_username_repository.dart';
import 'fakes/spoken.dart';

// Saturday 21 Nov 2026, 12:00 in India: week 2026-W47 (as the service's tests).
final _now = DateTime.utc(2026, 11, 21, 6, 30);
const _week = '2026-W47';
const _me = AppUser(uid: 'me', displayName: 'Viraaj');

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

class _Users implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Names implements DisplayNames {
  final saved = <(String, String)>[];
  bool fail = false;

  @override
  Future<void> save(String uid, String name) async {
    if (fail) throw StateError('offline');
    saved.add((uid, name));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The pins of the map, read by the real "near you" path.
class _Pins implements MapPinRepository {
  _Pins(this.pins, {this.down = false});

  final List<MapPin> pins;
  final bool down;

  @override
  Future<List<MapPin>> allPinsIn(String prefix) async => down
      ? throw Exception('no signal')
      : [
          for (final p in pins)
            if (p.cell.startsWith(prefix)) p,
        ];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const WalkPoint _here = (lat: 28.6139, lon: 77.2090);

MapPin _pin(String id, double lat, double lon) => MapPin(
      dogId: id,
      cell: encodeGeohash(lat, lon, precision: 7),
      kind: DogKind.street,
      name: id,
      seenAt: DateTime.now(),
    );

/// [pins]: no stand-in for the area's dog ids: the real provider runs, with a
/// position fix that takes [fix] to arrive, as a phone's does.
Widget _app(
  FakeBoardRepository board, {
  double textScale = 1.0,
  bool reduceMotion = false,
  List<String>? areaIds,
  List<MapPin>? pins,
  bool pinsDown = false,
  Duration fix = const Duration(milliseconds: 800),
  AppUser? user = _me,
  _Names? names,
  FakeUsernameRepository? usernames,
  bool dark = true,
  // The weekly board has the most to check; null is the app's own default.
  BoardPeriod? period = BoardPeriod.week,
  DateTime Function()? clock,
  // The tab that shows, as the router tells it; null is You by itself.
  ValueNotifier<int>? tab,
  // The dogs around the phone, asked at each read; else [areaIds].
  List<String>? Function()? areaNow,
}) =>
    ProviderScope(
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: user)),
        userRepositoryProvider.overrideWithValue(_Users()),
        policyDateProvider.overrideWithValue(kPolicyDatePlaceholder),
        boardRepositoryProvider.overrideWithValue(board),
        if (pins == null)
          areaDogIdsProvider.overrideWith(
              (_) async => areaNow == null ? areaIds : areaNow())
        else ...[
          myPositionProvider
              .overrideWith((_) => Future.delayed(fix, () => _here)),
          mapPinRepositoryProvider.overrideWithValue(_Pins(pins, down: pinsDown)),
        ],
        dogByIdProvider.overrideWith((_, _) async => null),
        displayNamesProvider.overrideWithValue(names ?? _Names()),
        if (usernames != null)
          usernameRepositoryProvider.overrideWithValue(usernames),
      ],
      child: MaterialApp(
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: _inTab(
          tab,
          period == null
              ? YouScreen(now: () => _now)
              : YouScreen(now: clock ?? () => _now, initialPeriod: period),
        ),
      ),
    );

Widget _inTab(ValueNotifier<int>? tab, Widget you) => tab == null
    ? you
    : ValueListenableBuilder(
        valueListenable: tab,
        child: you,
        // go_router keeps a hidden tab and stops its tickers.
        builder: (_, index, child) => ShellTabScope(
          index: index,
          cover: null,
          child: TickerMode(enabled: index == ShellTab.you, child: child!),
        ),
      );

Future<void> _show(WidgetTester tester, Widget app) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

final _board = FakeBoardRepository(
  mine: _s(points: 312, met: 23, added: 6, weekPoints: 74),
  rows: [
    BoardRow(uid: 'asha', score: _s(points: 128, met: 9, name: 'Asha')),
    BoardRow(
        uid: 'me',
        score: _s(points: 312, met: 23, added: 6, weekPoints: 74, name: 'Viraaj')),
    // No name of their own: never on the board, never "Someone" (R12).
    BoardRow(uid: 'shy', score: _s(points: 40, met: 30)),
    BoardRow(uid: 'gen', score: _s(points: 35, name: 'Warm Buddy')),
    BoardRow(uid: 'ravi', score: _s(points: 30, met: 2, added: 1, name: 'Ravi')),
    BoardRow(uid: 'old', score: _s(points: 900, week: '2026-W40', name: 'Old Timer')),
  ],
);

/// [n] named people, all ahead of a "me" on [mine] points this week.
FakeBoardRepository _crowd(int n, {required int mine}) => FakeBoardRepository(
      mine: _s(points: mine),
      rows: [
        for (var i = 0; i < n; i++)
          BoardRow(uid: 'p$i', score: _s(points: 500 - i * 10, name: 'P$i')),
        if (mine > 0) BoardRow(uid: 'me', score: _s(points: mine, name: 'Viraaj')),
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

  group('the board helpers', () {
    test('the week resets Monday 00:00 in India', () {
      expect(weekLeft(_now), const Duration(days: 1, hours: 12));
      expect(resetsInLabel(_now), 'RESETS IN 1D 12H');
      // Sunday 21:30 in India: hours, then minutes.
      expect(resetsInLabel(DateTime.utc(2026, 11, 22, 16)), 'RESETS IN 2H');
      expect(resetsInLabel(DateTime.utc(2026, 11, 22, 18, 10)), 'RESETS IN 20M');
    });

    test('what it takes to pass the one above', () {
      int pts(Score s) => s.value(BoardPeriod.week, BoardMetric.points, _week);
      final asha = BoardRow(uid: 'asha', score: _s(points: 128, name: 'Asha'));
      expect(pointsToPass(74, 128), 55);
      expect(youLine(rank: 2, mine: 74, above: asha, value: pts),
          'YOU · #2 · 55 PTS TO PASS ASHA');
      expect(youLine(rank: 1, mine: 128, value: pts), 'YOU · #1 · TOP DOG');
      expect(youLine(mine: 0, above: asha, value: pts),
          'YOU · 129 PTS TO PASS ASHA');
    });

    test('only people who chose a name are ranked', () {
      expect(
        [for (final r in namedRows(_board.rows)) r.uid],
        ['asha', 'me', 'ravi', 'old'],
      );
    });
  });

  group('the board on You', () {
    testWidgets('you: your name, level and what the next level needs',
        (tester) async {
      await _show(tester, _app(_board));
      expect(find.text('Viraaj'), findsWidgets);
      expect(find.text('TRACKER · 312 PTS'), findsOneWidget);
      expect(find.text('88 PTS TO RANGER'), findsOneWidget);
    });

    testWidgets('your numbers are read with what they count (sb52)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view
        ..physicalSize = const Size(400, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _show(tester, _app(_board));
      expect(
        spoken(tester),
        containsAllInOrder([
          'Your name, Viraaj. Change',
          'TRACKER · 312 PTS',
          '23\nMET',
          '6\nADDED',
          '#2\nTHIS WEEK',
          'THE BOARD',
        ]),
      );
      expect(headings(tester), containsAllInOrder(['You', 'THE BOARD']));
      semantics.dispose();
    });

    testWidgets('this week: the top three as dials, Top Dog on the first',
        (tester) async {
      await _show(tester, _app(_board));
      expect(_board.queries.first, (BoardPeriod.week, BoardMetric.points, _week));
      expect(find.byKey(const Key('board-dials')), findsOneWidget);
      expect(find.byKey(const Key('dial-top-dog')), findsOneWidget);
      expect(find.text('TOP DOG'), findsOneWidget);
      expect(
          find.byWidgetPredicate((w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith('Number 1, Top Dog, Asha')),
          findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('128 PTS'), findsOneWidget);
      expect(find.text('74 PTS'), findsOneWidget);
      expect(find.text('Ravi'), findsOneWidget);
      // Never a stand-in or a made-up name (R12).
      expect(find.text('Someone'), findsNothing);
      expect(find.text('Warm Buddy'), findsNothing);
      expect(find.text('40 PTS'), findsNothing);
      // Last written weeks ago: not on this week's board.
      expect(find.text('Old Timer'), findsNothing);
      expect(find.text('RESETS IN 1D 12H'), findsOneWidget);
      // Second, on screen: no pinned line.
      expect(find.byKey(const Key('you-bar')), findsNothing);
    });

    testWidgets('the board opens on All time', (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board, period: null));
      expect(board.queries.first,
          (BoardPeriod.allTime, BoardMetric.points, _week));
      expect(find.text('Old Timer'), findsOneWidget);
      expect(find.byKey(const Key('board-resets')), findsNothing);
    });

    testWidgets('a pull that fails keeps the board and says so (sb47)',
        (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board));
      expect(find.text('Asha'), findsOneWidget);
      board.offline = true;
      await tester
          .widget<LargeTitleScaffold>(find.byType(LargeTitleScaffold))
          .onRefresh!();
      await tester.pumpAndSettle();
      expect(find.text('Asha'), findsOneWidget);
      expect(find.textContaining('couldn’t refresh the board'), findsOneWidget);
    });

    testWidgets('pulls that fail one after another say so once (sb47)',
        (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board));
      board.offline = true;
      for (var i = 0; i < 3; i++) {
        await tester
            .widget<LargeTitleScaffold>(find.byType(LargeTitleScaffold))
            .onRefresh!();
        await tester.pumpAndSettle();
      }
      final words = find.textContaining('couldn’t refresh the board');
      expect(words, findsOneWidget);
      // Its four seconds, and no more of them waiting behind it.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(words, findsNothing);
    });

    testWidgets('a failed pull in a new week does not show last week (sb47)',
        (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      var now = _now;
      await _show(tester, _app(board, clock: () => now));
      expect(find.text('Asha'), findsOneWidget);
      now = now.add(const Duration(days: 7));
      board.offline = true;
      await tester
          .widget<LargeTitleScaffold>(find.byType(LargeTitleScaffold))
          .onRefresh!();
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t load the board'), findsOneWidget);
    });

    testWidgets('back on You: the board is read again (sb49)', (tester) async {
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      await _show(tester, _app(board, tab: tab));
      expect(board.queries, hasLength(1));
      expect(find.text('Zoya'), findsNothing);

      // A dog is met on the Scan tab, and somebody passes you meanwhile.
      tab.value = ShellTab.scan;
      await tester.pumpAndSettle();
      expect(board.queries, hasLength(1));
      board.rows.add(BoardRow(uid: 'zoya', score: _s(points: 500, name: 'Zoya')));
      tab.value = ShellTab.you;
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
      expect(board.queries, hasLength(2));
    });

    testWidgets('back on You with no signal: the board stays, no message (sb49)',
        (tester) async {
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board, tab: tab));
      board.offline = true;
      tab.value = ShellTab.scan;
      await tester.pumpAndSettle();
      tab.value = ShellTab.you;
      await tester.pumpAndSettle();
      expect(board.queries, hasLength(2));
      expect(find.text('Asha'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the app opened again in a new week reads that week (sb49)',
        (tester) async {
      var now = _now;
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      await _show(tester, _app(board, clock: () => now));
      expect(find.text('Asha'), findsOneWidget);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      now = now.add(const Duration(days: 7));
      board.rows.add(BoardRow(
          uid: 'zoya', score: _s(points: 12, week: weekKeyOf(now), name: 'Zoya')));
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
    });

    BoardRow zoya() =>
        BoardRow(uid: 'zoya', score: _s(points: 500, name: 'Zoya'));

    testWidgets('back from Add dog, opened over You: the board is read again '
        '(sb49)', (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      await _show(tester, _app(board));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.push(CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const Scaffold(body: Text('New dog')),
      )));
      await tester.pumpAndSettle();
      expect(board.queries, hasLength(1));
      board.rows.add(zoya());
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
    });

    testWidgets('back on You with the dogs’ board open: your own place is read '
        'again too (sb49)', (tester) async {
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      Finder place(String text) => find.descendant(
          of: find.byKey(const Key('you-rank')), matching: find.text(text));
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      await _show(tester, _app(board, tab: tab, areaIds: ['bruno']));
      await tester.tap(find.byKey(const Key('board-dogs')));
      await tester.pumpAndSettle();
      expect(place('#2'), findsOneWidget);
      tab.value = ShellTab.scan;
      await tester.pumpAndSettle();
      board.rows.add(zoya());
      tab.value = ShellTab.you;
      await tester.pumpAndSettle();
      expect(place('#3'), findsOneWidget);
    });

    testWidgets('a pull that fails is said, also when the app was left '
        'meanwhile (sb49)', (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board));
      final hold = board.hold = Completer<void>();
      final pull = tester
          .widget<LargeTitleScaffold>(find.byType(LargeTitleScaffold))
          .onRefresh!();
      await tester.pump();
      // Control Centre, down and up again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      board.offline = true;
      hold.complete();
      await pull;
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('couldn’t refresh the board'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('back on You in a new week: the wait shows, not an empty board '
        '(sb49)', (tester) async {
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      var now = _now;
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board, clock: () => now, tab: tab));
      tab.value = ShellTab.scan;
      await tester.pumpAndSettle();
      now = now.add(const Duration(days: 7));
      final hold = board.hold = Completer<void>();
      tab.value = ShellTab.you;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      const nobody = 'Scan a dog someone else added and you’re on the board.';
      expect(find.text(nobody), findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text(nobody), findsOneWidget);
    });

    testWidgets('the week ends while You is open: the new week is read (sb49)',
        (tester) async {
      var now = _now;
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      await _show(tester, _app(board, clock: () => now));
      expect(find.text('Asha'), findsOneWidget);
      final left = weekLeft(now) + const Duration(seconds: 2);
      now = now.add(left);
      board.rows.add(BoardRow(
          uid: 'zoya', score: _s(points: 12, week: weekKeyOf(now), name: 'Zoya')));
      await tester.pump(left);
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
      expect(board.queries, hasLength(2));
    });

    testWidgets('an old answer that comes late does not replace a newer board '
        '(sb49)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      final board = FakeBoardRepository(mine: _board.mine, rows: [..._board.rows]);
      final hold = board.hold = Completer<void>();
      await tester.pumpWidget(_app(board, tab: tab));
      await tester.pump();
      expect(board.queries, hasLength(1));
      tab.value = ShellTab.scan;
      await tester.pump();
      board
        ..hold = null
        ..rows.add(zoya());
      tab.value = ShellTab.you;
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Zoya'), findsOneWidget);
    });

    testWidgets('all time', (tester) async {
      final board = FakeBoardRepository(mine: _board.mine, rows: _board.rows);
      await _show(tester, _app(board));
      await tester.tap(find.byKey(const Key('board-period')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-All time')));
      await tester.pumpAndSettle();
      expect(board.queries.last,
          (BoardPeriod.allTime, BoardMetric.points, _week));
      expect(find.text('Old Timer'), findsOneWidget);
      expect(find.text('900 PTS'), findsOneWidget);
      expect(find.byKey(const Key('board-resets')), findsNothing);
    });

    testWidgets('rows 4 to 10 under the dials, then the line pinned to you',
        (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(390 * 3, 2600 * 3);
      addTearDown(tester.view.reset);
      await _show(tester, _app(_crowd(12, mine: 100)));
      for (var i = 3; i < 10; i++) {
        expect(find.byKey(ValueKey('board-row-p$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('board-row-p10')), findsNothing);
      expect(find.text('YOU · #13 · 291 PTS TO PASS P11'), findsOneWidget);
    });

    testWidgets('usernames under the dials and in the rows; none for people '
        'without one (sb39)', (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(390 * 3, 2600 * 3);
      addTearDown(tester.view.reset);
      await _show(tester, _app(_crowd(12, mine: 100),
          usernames: FakeUsernameRepository(
              names: {'p0': 'pal_zero', 'p4': 'pal.four'})));
      expect(find.byKey(const ValueKey('dial-handle-1')), findsOneWidget);
      expect(find.text('@pal_zero'), findsOneWidget);
      expect(find.byKey(const ValueKey('dial-handle-2')), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('board-row-p4')),
              matching: find.textContaining('@pal.four · ')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('board-row-p5')),
              matching: find.textContaining('@')),
          findsNothing);
    });

    testWidgets('not on the board yet: what it takes to get on it',
        (tester) async {
      await _show(tester, _app(_crowd(3, mine: 0)));
      expect(find.text('YOU · 481 PTS TO PASS P2'), findsOneWidget);
    });

    testWidgets('an empty board says how to get on it', (tester) async {
      await _show(tester, _app(FakeBoardRepository()));
      expect(find.text('PUP · 0 PTS'), findsOneWidget);
      expect(
          find.text('Scan a dog someone else added and you’re on the board.'),
          findsOneWidget);
      expect(find.byKey(const Key('board-dials')), findsNothing);
    });

    testWidgets('Reduce Motion: everything in place at once, nothing pulses',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(_app(_board, reduceMotion: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('128 PTS'), findsOneWidget);
      expect(find.byKey(const Key('dial-top-dog')), findsOneWidget);
      // Nothing left to animate: no spring, no count, no glow.
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.binding.hasScheduledFrame, isFalse);
      // The rank-up tap's timer, if an earlier test left a lower rank.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a screen reader can press the name, the username and the podium',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _show(tester, _app(_board, usernames: FakeUsernameRepository(names: {'me': 'vee_k'})));
      expect(deadButtons(tester), isEmpty);
      tester.semantics.tap(find.semantics.byLabel(RegExp('^Your name, .*Change')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('name-edit-field')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('your name changes in place and waits for the board',
        (tester) async {
      final names = _Names();
      await _show(tester, _app(_board, names: names));
      await tester.tap(find.byKey(const Key('you-name')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('name-edit-field')), 'Someone');
      await tester.tap(find.byKey(const Key('name-edit-done')));
      await tester.pumpAndSettle();
      expect(find.text('Pick a name of your own.'), findsOneWidget);
      expect(names.saved, isEmpty);

      names.fail = true;
      await tester.enterText(find.byKey(const Key('name-edit-field')), ' Vee ');
      await tester.tap(find.byKey(const Key('name-edit-done')));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save. Check your connection and try again."),
          findsOneWidget);

      names.fail = false;
      await tester.tap(find.byKey(const Key('name-edit-done')));
      await tester.pumpAndSettle();
      expect(names.saved, [('me', 'Vee')]);
      expect(find.byKey(const Key('name-edit-field')), findsNothing);
    });

    testWidgets('R9-2: the card says what you met, added and your place',
        (tester) async {
      await _show(tester, _app(_board));
      Finder inStat(String key, String text) => find.descendant(
          of: find.byKey(Key(key)), matching: find.text(text));
      expect(find.byKey(const Key('you-card')), findsOneWidget);
      expect(inStat('you-met', '23'), findsOneWidget);
      expect(inStat('you-added', '6'), findsOneWidget);
      expect(inStat('you-rank', '#2'), findsOneWidget);
      expect(inStat('you-rank', 'THIS WEEK'), findsOneWidget);
    });

    testWidgets('R9-2: the ladder marks you between your rank and the next',
        (tester) async {
      await _show(tester, _app(_board));
      final ladder = find.byKey(const Key('rank-ladder'));
      expect(ladder, findsOneWidget);
      Finder inLadder(String text) =>
          find.descendant(of: ladder, matching: find.text(text));
      for (final l in ['Pup', 'Sniffer', 'Tracker', 'Ranger', 'Pack', 'leader']) {
        expect(inLadder(l), findsOneWidget);
      }
      expect(inLadder('YOU'), findsOneWidget);
      // 312 points: past Tracker (150), most of the way to Ranger (400).
      final you = tester.getCenter(find.byKey(const Key('ladder-you'))).dx;
      final tracker = tester.getCenter(inLadder('Tracker')).dx;
      final ranger = tester.getCenter(inLadder('Ranger')).dx;
      expect(you, greaterThan(tracker + (ranger - tracker) * 0.5));
      expect(you, lessThan(ranger));
      expect(
          tester.widget<Text>(find.byKey(const Key('ladder-next'))).data,
          '88 PTS TO RANGER');
      // The rank you hold is the bold one.
      expect(tester.widget<Text>(inLadder('Tracker')).style?.fontWeight,
          FontWeight.w600);
      expect(tester.widget<Text>(inLadder('Ranger')).style?.fontWeight,
          FontWeight.w400);
    });

    testWidgets('R9-2: at the top rank there is no next one', (tester) async {
      await _show(tester, _app(FakeBoardRepository(mine: _s(points: 1200))));
      expect(find.text('THE TOP RANK'), findsOneWidget);
    });

    test('R9-2: where points stand on the ladder', () {
      expect(RankLadder.positionOf(0), 0);
      expect(RankLadder.positionOf(25), 0.5);
      expect(RankLadder.positionOf(50), 1);
      expect(RankLadder.positionOf(275), 2.5);
      expect(RankLadder.positionOf(1000), 4);
      expect(RankLadder.positionOf(5000), 4);
    });

    // R9-3: names are never cut short.
    const long = 'Alexandria Montgomery-Wellington Fitzroy';
    testWidgets('R9-3: a 40-character name is whole and wraps, on the '
        'card, on a dial and in a row', (tester) async {
      expect(long.length, 40);
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(375 * 3, 2400 * 3);
      addTearDown(tester.view.reset);
      final board = FakeBoardRepository(
        mine: _s(points: 20),
        rows: [
          BoardRow(uid: 'a', score: _s(points: 300, name: long)),
          BoardRow(uid: 'b', score: _s(points: 200, name: 'Bea')),
          BoardRow(uid: 'c', score: _s(points: 100, name: 'Cy')),
          BoardRow(uid: 'd', score: _s(points: 50, name: '$long.')),
          BoardRow(uid: 'me', score: _s(points: 20, name: long)),
        ],
      );
      await _show(
          tester,
          _app(board,
              user: const AppUser(uid: 'me', displayName: long)));
      expect(tester.takeException(), isNull);

      void wraps(Finder text, double lineHeight) {
        expect(text, findsOneWidget);
        final p = tester.renderObject<RenderParagraph>(text);
        expect(p.maxLines, isNull);
        expect(p.overflow, TextOverflow.clip);
        expect(p.didExceedMaxLines, isFalse);
        expect(p.size.height, greaterThan(lineHeight * 1.5));
      }

      // The top dial, the 4th row and your own row (5th).
      wraps(find.byKey(const ValueKey('dial-name-1')), 25);
      wraps(
          find.descendant(
              of: find.byKey(const ValueKey('board-row-d')),
              matching: find.text('$long.')),
          22);
      wraps(
          find.descendant(
              of: find.byKey(const ValueKey('board-row-me')),
              matching: find.text(long)),
          22);
      // The card: the name and its pencil, over more than one line.
      wraps(
          find.descendant(
              of: find.byKey(const Key('you-name')),
              matching: find.byType(Text)),
          32);
    });

    testWidgets('R9-3: the pinned line to you shows a 40-character name whole',
        (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(375 * 3, 2400 * 3);
      addTearDown(tester.view.reset);
      // Below the 10 shown places, with a long name just above you.
      final board = FakeBoardRepository(
        mine: _s(points: 50),
        rows: [
          for (var i = 0; i < 10; i++)
            BoardRow(uid: 'p$i', score: _s(points: 500 - i * 10, name: 'P$i')),
          BoardRow(uid: 'q', score: _s(points: 60, name: long)),
          BoardRow(uid: 'me', score: _s(points: 50, name: 'Viraaj')),
        ],
      );
      await _show(tester, _app(board));
      expect(tester.takeException(), isNull);
      final bar = find.descendant(
          of: find.byKey(const Key('you-bar')), matching: find.byType(Text));
      expect(bar, findsOneWidget);
      final p = tester.renderObject<RenderParagraph>(bar);
      expect(p.text.toPlainText(), contains('TO PASS ${long.toUpperCase()}'));
      expect(p.maxLines, isNull);
      expect(p.overflow, TextOverflow.clip);
      expect(p.didExceedMaxLines, isFalse);
      expect(p.size.height, greaterThan(p.text.style!.fontSize! * 1.8));
    });

    for (final dark in [false, true]) {
      testWidgets('fits at 1.5x text, ${dark ? 'dark' : 'light'}',
          (tester) async {
        tester.view
          ..devicePixelRatio = 3
          ..physicalSize = const Size(360 * 3, 1800 * 3);
        addTearDown(tester.view.reset);
        await _show(tester, _app(_board, textScale: 1.5, dark: dark));
        expect(tester.takeException(), isNull);
        expect(find.text('TRACKER · 312 PTS'), findsOneWidget);
      });
    }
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
      await _show(tester, _app(board, areaIds: ['bruno', 'kalu']));
      await tester.tap(find.byKey(const Key('board-dogs')));
      await tester.pumpAndSettle();
      // A record holding a List compares the List by identity: check each part.
      final (period, week, ids) = board.dogQueries.single;
      expect((period, week), (BoardPeriod.week, thisWeek));
      expect(ids, ['bruno', 'kalu']);
      expect(find.text('Bruno'), findsOneWidget);
      expect(find.text('3 SCANS'), findsOneWidget);
      expect(find.text('Moti'), findsNothing);
      expect(find.text('Kalu'), findsNothing); // its week is over

      await tester.tap(find.byKey(const Key('board-scope')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-Everywhere')));
      await tester.pumpAndSettle();
      expect(board.dogQueries.last, (BoardPeriod.week, thisWeek, null));
      expect(find.text('Moti'), findsOneWidget);

      await tester.tap(find.byKey(const Key('board-period')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-All time')));
      await tester.pumpAndSettle();
      expect(find.text('90 SCANS'), findsOneWidget);
    });

    // R9-4: read once and let go, the area's provider was dropped before the
    // phone had a position, and the board said it couldn't load.
    testWidgets('Dogs, near you, with a slow position fix: the board loads',
        (tester) async {
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await _show(
          tester,
          _app(board, pins: [
            _pin('kalu', 28.6200, 77.2150),
            _pin('bruno', 28.6140, 77.2091),
          ]));
      await tester.tap(find.byKey(const Key('board-dogs')));
      // Frames go by while the phone looks for itself.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t load'), findsNothing);
      final (_, _, ids) = board.dogQueries.single;
      expect(ids, ['bruno', 'kalu']); // nearest first
      expect(find.text('Bruno'), findsOneWidget);

      // And again from a pull-down's reload, by way of the menus.
      await tester.tap(find.byKey(const Key('board-period')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-All time')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t load'), findsNothing);
      expect(find.text('90 SCANS'), findsOneWidget);
    });

    testWidgets('near you with the pins unread says so, not location (sb47)',
        (tester) async {
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await _show(tester, _app(board, pins: const [], pinsDown: true));
      await tester.tap(find.byKey(const Key('board-dogs')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t load the board'), findsOneWidget);
      expect(find.textContaining('Turn on location'), findsNothing);
    });

    testWidgets('back on You while the phone can’t find itself: the dogs near '
        'you stay (sb49)', (tester) async {
      final tab = ValueNotifier(ShellTab.you);
      addTearDown(tab.dispose);
      List<String>? area = ['bruno', 'kalu'];
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await _show(tester, _app(board, areaNow: () => area, tab: tab));
      await tester.tap(find.byKey(const Key('board-dogs')));
      await tester.pumpAndSettle();
      expect(find.text('Bruno'), findsOneWidget);
      tab.value = ShellTab.scan;
      await tester.pumpAndSettle();
      area = null;
      tab.value = ShellTab.you;
      await tester.pumpAndSettle();
      expect(find.text('Bruno'), findsOneWidget);
      expect(find.textContaining('Turn on location'), findsNothing);
    });

    testWidgets('near you without a location says how to get one',
        (tester) async {
      final board = FakeBoardRepository(mine: const Score(), dogs: dogs);
      await _show(tester, _app(board));
      await tester.tap(find.byKey(const Key('board-dogs')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Turn on location'), findsOneWidget);
      expect(board.dogQueries, isEmpty);
    });
  });
}
