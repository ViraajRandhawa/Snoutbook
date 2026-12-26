import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pawid/core/motion/haptics.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/board/board_repository.dart';
import 'package:pawid/data/board/pack_board.dart';
import 'package:pawid/features/register/presentation/celebration.dart';

import '../../fakes/fake_board_repository.dart';
import '../../fakes/spoken.dart';
import '../../fakes/small_phone.dart';

// Saturday 21 Nov 2026 in India: week 2026-W47.
final _now = DateTime.utc(2026, 11, 21, 6, 30);
const _week = '2026-W47';
const _me = AppUser(uid: 'me', displayName: 'Viraaj');

Score _s(int week, {int all = 0, String? name}) => Score(
      points: all == 0 ? week : all,
      weekKey: _week,
      weekPoints: week,
      name: name,
    );

BoardRow _r(String uid, int week, {String? name, int all = 0}) =>
    BoardRow(uid: uid, score: _s(week, all: all, name: name));

final _photo =
    Uint8List.fromList(img.encodeJpg(img.Image(width: 40, height: 30)));

Widget _app(
  FakeBoardRepository board, {
  bool reduceMotion = false,
  int points = 10,
  List<String>? taps,
  double textScale = 1,
  bool dark = false,
}) =>
    ProviderScope(
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FakeAuthRepository(initialUser: _me)),
        boardRepositoryProvider.overrideWithValue(board),
      ],
      child: MaterialApp(
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: CelebrationScreen(
          dogId: 'k7q2xd9Lm',
          dogName: 'Bruno',
          keyPhoto: _photo,
          points: points,
          now: () => _now,
          onOpenDog: () => taps?.add('open'),
          onAddAnother: () => taps?.add('another'),
          onDone: () => taps?.add('done'),
        ),
      ),
    );

// Asha 90 above; you were 50 and are now 60, past Ravi at 55.
final _board = FakeBoardRepository(
  mine: _s(60, all: 40),
  rows: [
    _r('asha', 90, name: 'Asha'),
    _r('me', 60, name: 'Viraaj', all: 40),
    _r('ravi', 55, name: 'Ravi'),
    _r('gen', 52, name: 'Warm Buddy'),
    _r('kiran', 20, name: 'Kiran'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> haptics;

  setUp(() {
    haptics = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments as String);
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(Haptics.channel, null);
  });

  test('entryCode is the first six letters and digits, upper case', () {
    expect(entryCode('k7q2xd9Lm'), 'K7Q2XD');
    expect(entryCode('a-b_c'), 'ABC');
  });

  group('boardStripFor', () {
    test('you, the one above, and the one you just passed', () {
      final rows = namedRows(_board.rows);
      final s = boardStripFor(rows,
          uid: 'me', myName: 'Viraaj', gained: 10, week: _week)!;
      expect(s.rank, 2);
      expect(s.passed, 'ravi');
      expect([for (final r in s.rows) r.uid], ['asha', 'me', 'ravi']);
    });

    test('nobody passed when the add did not move you', () {
      final s = boardStripFor(namedRows(_board.rows),
          uid: 'me', myName: 'Viraaj', gained: 2, week: _week)!;
      expect(s.passed, isNull);
    });

    test('a generated name is never in the strip', () {
      final s = boardStripFor(
          namedRows([_r('me', 60, name: 'Viraaj'), _r('gen', 58, name: 'Warm Buddy')]),
          uid: 'me',
          myName: 'Viraaj',
          gained: 10,
          week: _week)!;
      expect([for (final r in s.rows) r.uid], ['me']);
    });

    test('null when you are not on the board', () {
      expect(
          boardStripFor(namedRows(_board.rows),
              uid: 'nobody', myName: 'X', gained: 10, week: _week),
          isNull);
    });
  });

  testWidgets('"is in the book" is a heading (sb52)', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(_board, taps: <String>[]));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(headings(tester), ['Bruno is in the book']);
    semantics.dispose();
  });

  testWidgets('the photo drops, the stamp lands, points, level and board',
      (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(_app(_board, taps: taps));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.text('Bruno is in the book'), findsOneWidget);
    expect(find.text('ENTRY K7Q2XD'), findsOneWidget);
    expect(find.text('+10'), findsOneWidget);
    // 40 points: Pup (0) on the way to Sniffer.
    final next = nextLevel(40)!;
    expect(find.text('${next.from - 40} TO ${next.name.toUpperCase()}'),
        findsOneWidget);
    expect(find.text('#2 THIS WEEK'), findsOneWidget);
    expect(find.text('Ravi'), findsOneWidget);
    expect(find.text('Warm Buddy'), findsNothing);
    expect(find.text('Someone'), findsNothing);
    // Landing, the level bar, passing Ravi.
    expect(haptics, contains('HapticFeedbackType.heavyImpact'));
    expect(haptics, contains('HapticFeedbackType.mediumImpact'));
    expect(haptics, contains('HapticFeedbackType.lightImpact'));

    for (final key in ['celebration-open', 'celebration-add-another']) {
      // Below the board strip: a lazy list builds it only when scrolled to.
      await tester.scrollUntilVisible(find.byKey(Key(key)), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
    }
    await tester.tap(find.byKey(const Key('celebration-done')));
    expect(taps, ['open', 'another', 'done']);
    expect(find.text('Open Bruno’s page'), findsOneWidget);
  });

  testWidgets('a 40-character name shows whole on the strip, its row grows',
      (tester) async {
    // An iPhone's width, where it can't fit on one line.
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    const long = 'Sreenivasaraghavan Lakshminarayanan Iyer';
    expect(long.length, 40);
    final board = FakeBoardRepository(
      mine: _s(60, all: 40),
      rows: [
        _r('asha', 90, name: 'Asha'),
        _r('me', 60, name: 'Viraaj', all: 40),
        _r('ravi', 55, name: long),
      ],
    );
    await tester.pumpWidget(_app(board));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final name = find.text(long);
    expect(name, findsOneWidget, reason: 'never "Sreenivasaraghavan La..."');
    final widget = tester.widget<Text>(name);
    expect(widget.maxLines, isNull);
    expect(widget.overflow, isNull);
    // Wrapped onto more lines, and not clipped by its row.
    final para = tester.renderObject<RenderBox>(name);
    expect(para.size.height, greaterThan(30));
    expect(para.size.height,
        closeTo(para.getMinIntrinsicHeight(para.size.width), 0.5));
    expect(
        tester.getSize(find.byKey(const ValueKey('strip-ravi'))).height,
        greaterThan(48));
    expect(tester.getSize(find.byKey(const ValueKey('strip-me'))).height, 48);
  });

  testWidgets('an add over the day\'s limit says so', (tester) async {
    await tester.pumpWidget(_app(_board, points: 0));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('ALREADY COUNTED'), findsOneWidget);
    expect(find.text('+0'), findsNothing);
  });

  testWidgets('Reduce Motion: a fade, no confetti, one success haptic',
      (tester) async {
    await tester.pumpWidget(_app(_board, reduceMotion: true));
    expect(find.byKey(const Key('celebration-confetti')), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.text('ENTRY K7Q2XD'), findsOneWidget);
    expect(find.text('#2 THIS WEEK'), findsOneWidget);
    expect(haptics, ['HapticFeedbackType.mediumImpact']);
  });

  testWidgets('fits a small phone at the largest text (sb52)', (tester) async {
    smallPhoneLargestText(tester);
    // The two longest rank names.
    final ranger = FakeBoardRepository(
        mine: _s(60, all: 480), rows: [_r('me', 60, all: 480)]);
    await tester.pumpWidget(_app(ranger, textScale: 3.1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('PACK LEADER'), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('RANGER'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a small phone at 1.5x text in dark', (tester) async {
    tester.view.physicalSize = const Size(750, 1334);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_board, textScale: 1.5, dark: true));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
