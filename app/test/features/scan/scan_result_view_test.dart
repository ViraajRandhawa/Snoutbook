import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/scan/application/area_round.dart' show kAiMatching;
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/scan/presentation/scan_wait.dart';

import '../../fakes/fake_comments_repository.dart';
import '../../fakes/fake_confirmation_repository.dart';
import '../../fakes/spoken.dart';

// A 1x1 PNG, so the photo decodes like a real one.
final _photo = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

Dog _dog(String id, String name, {String? breed, String? photo}) => Dog(
      id: id,
      name: name,
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'unsure',
      temperamentTags: const ['friendly'],
      registeredBy: 'alice',
      breedLabel: breed,
      photoBase64: photo,
    );

final _fofo = _dog('k7qm2xab', 'Fofo', breed: 'beagle');
final _bruno = _dog('d2', 'Bruno');
final _kaalu = _dog('d3', 'Kaalu');

Widget _app(
  Widget home, {
  bool reduceMotion = false,
  double textScale = 1.0,
  FakeConfirmationRepository? confirmations,
  ThemeData? theme,
}) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => Scaffold(body: home)),
    GoRoute(
      path: '/dog/:dogId',
      builder: (_, s) =>
          Scaffold(body: Text('profile ${s.pathParameters['dogId']}')),
    ),
    GoRoute(
      path: '/register',
      builder: (_, _) => const Scaffold(body: Text('register page')),
    ),
  ]);
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(
        FakeAuthRepository(
          initialUser: const AppUser(uid: 'me', displayName: 'Me'),
        ),
      ),
      commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
      confirmationRepositoryProvider.overrideWithValue(
          confirmations ?? FakeConfirmationRepository()),
    ],
    child: MaterialApp.router(
      theme: theme ?? buildDarkTheme(),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduceMotion,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
    ),
  );
}

Widget _view(
  ScanResult result, {
  VoidCallback? onReset,
  Widget? extra,
  Future<MeetSlip?> Function(String dogId, String? scanId)? onConfirmMeet,
}) =>
    ScanResultView(
      photo: _photo,
      result: result,
      onReset: onReset ?? () {},
      rejectedAction: extra,
      onConfirmMeet: onConfirmMeet,
    );

ScanResult _result(
  ScanOutcome outcome, {
  Dog? dog,
  double? score,
  bool? nearby,
  List<ScanCandidate> others = const [],
  String? scanId,
}) =>
    ScanResult(
      outcome: outcome,
      matchedDog: dog,
      score: score,
      nearby: nearby,
      others: others,
      rank: 0,
      confirmation: scanId == null
          ? null
          : ConfirmationTicket(
              scanId: scanId,
              crop: _photo,
              breedTop3: const [],
              pipelineVersion: 'test',
            ),
    );

/// A phone-width window, tall enough that the whole result is laid out (the
/// default 800x600 test window is filled by the photo alone, so a lazy
/// ListView never builds what is under it).
void _phone(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 3
    ..physicalSize = const Size(390 * 3, 1600 * 3);
  addTearDown(tester.view.reset);
}

/// The score bar's spoken label (read off the widget, so the test doesn't
/// need the semantics tree switched on).
Finder _semantics(String label) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == label);

void main() {
  for (final build in [buildLightContrastTheme, buildDarkContrastTheme]) {
    testWidgets('Increase Contrast: the filled ticks stand out '
        '(${build == buildDarkContrastTheme ? 'dark' : 'light'}, sb52)',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
          _view(_result(ScanOutcome.uncertain, dog: _fofo, score: 0.74)),
          theme: build()));
      await tester.pumpAndSettle();
      final ticks = tester
          .widgetList<Container>(find.descendant(
              of: find.ancestor(
                  of: find.text('74%'), matching: find.byType(Row)).first,
              matching: find.byType(Container)))
          .map((c) => c.color!.computeLuminance() + .05)
          .toList();
      expect(ticks, hasLength(20));
      final ratio = ticks.first / ticks.last;
      expect(ratio > 1 ? ratio : 1 / ratio, greaterThanOrEqualTo(4.5));
    });
  }

  group('the reveal', () {
    // The result takes the wait's place on the same page, so nothing moves the
    // screen reader there: the headline has to say itself.
    for (final (what, result, headline) in [
      ('a match', _result(ScanOutcome.match, dog: _fofo, score: 0.91), 'It’s Fofo.'),
      ('a question', _result(ScanOutcome.uncertain, dog: _fofo, score: 0.74), 'Is it Fofo?'),
      ('no match', _result(ScanOutcome.weak, dog: _fofo, score: 0.4), 'We don’t know this one yet'),
      ('no dog', const ScanResult(outcome: ScanOutcome.rejected, rejectionReason: RejectionReason.noDog), 'We can’t see a dog'),
      ('too far', const ScanResult(outcome: ScanOutcome.rejected, rejectionReason: RejectionReason.tooSmall), 'That’s a bit far away'),
    ]) {
      testWidgets('$what is announced, and every action is a button', (tester) async {
        final semantics = tester.ensureSemantics();
        _phone(tester);
        await tester.pumpWidget(_app(_view(result)));
        await tester.pumpAndSettle();
        expect(announced(tester), [headline]);
        expect(headings(tester), [headline]);
        expect(unmarkedButtons(tester), isEmpty);
        semantics.dispose();
      });
    }

    testWidgets('a match asserts, highlighted, with the three actions',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(ScanOutcome.match,
          dog: _fofo, score: 0.91, nearby: true))));
      await tester.pumpAndSettle();

      expect(find.text('WE KNOW THIS DOG'), findsOneWidget);
      expect(find.text('Fofo.'), findsOneWidget);
      expect(find.text('This is very likely Fofo.'), findsOneWidget);
      expect(_semantics('91% match'), findsOneWidget);
      expect(find.text('K7QM2X'), findsOneWidget);
      expect(find.text('BEAGLE · USUALLY SEEN AROUND HERE'), findsOneWidget);
      for (final label in ['Open page', 'Comment', 'Scan again']) {
        expect(find.text(label), findsOneWidget);
      }

      await tester.tap(find.text('Open page'));
      await tester.pumpAndSettle();
      expect(find.text('profile k7qm2xab'), findsOneWidget);
    });

    testWidgets('a mid-band result asks instead of asserting', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
          _app(_view(_result(ScanOutcome.uncertain, dog: _fofo, score: 0.74))));
      await tester.pumpAndSettle();

      expect(find.text('Is it Fofo?'), findsOneWidget);
      expect(find.text('LOOKS LIKE A MATCH'), findsOneWidget);
      expect(find.text('WE KNOW THIS DOG'), findsNothing);
      expect(find.text('Fofo.'), findsNothing);
      expect(_semantics('74% similar'), findsOneWidget);
      expect(find.text('Compare'), findsOneWidget);
    });

    testWidgets('Scan again resets', (tester) async {
      _phone(tester);
      var resets = 0;
      await tester.pumpWidget(_app(_view(
          _result(ScanOutcome.match, dog: _fofo, score: 0.9),
          onReset: () => resets++)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan again'));
      expect(resets, 1);
    });

    testWidgets('Comment opens the dog\'s comments over the result',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(
          _app(_view(_result(ScanOutcome.match, dog: _fofo, score: 0.9))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Comment'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.descendant(
            of: find.byType(BottomSheet), matching: find.text('COMMENTS')),
        findsOneWidget,
      );
    });

    testWidgets('Reduce Motion shows everything on the first frame',
        (tester) async {
      _phone(tester);
      Opacity bodyOpacity() => tester.widget<Opacity>(find
          .ancestor(
              of: find.text('This is very likely Fofo.'),
              matching: find.byType(Opacity))
          .first);

      await tester.pumpWidget(_app(
          _view(_result(ScanOutcome.match, dog: _fofo, score: 0.9)),
          reduceMotion: true));
      await tester.pump();
      expect(bodyOpacity().opacity, 1);

      // With motion on, the same frame is the start of the reveal.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          _app(_view(_result(ScanOutcome.match, dog: _fofo, score: 0.9))));
      await tester.pump();
      expect(bodyOpacity().opacity, lessThan(1));
      await tester.pumpAndSettle();
      expect(bodyOpacity().opacity, 1);
    });

    testWidgets('holds at 1.5x text without overflow', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
          _view(_result(ScanOutcome.match,
              dog: _dog('x', 'Professor Biscuit'), score: 0.88)),
          textScale: 1.5));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the other states', () {
    // On Android a node that is also a picture is read as one, not as a button.
    testWidgets('a row with the dog\'s photo is a button, not a picture',
        (tester) async {
      final semantics = tester.ensureSemantics();
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(
        ScanOutcome.uncertain,
        dog: _dog('p', 'Fofo', photo: base64Encode(_photo)),
        score: 0.74,
        others: [ScanCandidate(dog: _bruno, score: 0.69)],
      ))));
      await tester.pumpAndSettle();
      final row = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData())
          .singleWhere((d) => d.label.startsWith('Fofo\n'));
      expect(row.flagsCollection.isButton, isTrue);
      expect(row.flagsCollection.isImage, isFalse);
      semantics.dispose();
    });

    testWidgets('several candidates line up to compare', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(
        ScanOutcome.uncertain,
        dog: _fofo,
        score: 0.74,
        others: [
          ScanCandidate(dog: _bruno, score: 0.69),
          ScanCandidate(dog: _kaalu, score: 0.63),
        ],
      ))));
      await tester.pumpAndSettle();

      expect(find.text('A few dogs look like this'), findsOneWidget);
      expect(find.text('None is a sure match. Open one to compare.'),
          findsOneWidget);
      expect(find.text('Is it Fofo?'), findsNothing);
      expect(find.text('69% SIMILAR'), findsOneWidget);
      expect(find.text('Register this dog'), findsOneWidget);

      await tester.tap(find.text('Bruno'));
      await tester.pumpAndSettle();
      expect(find.text('profile d2'), findsOneWidget);
    });

    testWidgets('a confident match never shows the other candidates',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(
        ScanOutcome.match,
        dog: _fofo,
        score: 0.93,
        others: [ScanCandidate(dog: _bruno, score: 0.6)],
      ))));
      await tester.pumpAndSettle();
      expect(find.text('Fofo.'), findsOneWidget);
      expect(find.text('Bruno'), findsNothing);
    });

    testWidgets('a weak result names nobody in the headline', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
          _view(_result(ScanOutcome.weak, dog: _fofo, score: 0.41))));
      await tester.pumpAndSettle();

      expect(find.text('We don’t know this one yet'), findsOneWidget);
      expect(find.text('NOT ON FILE YET'), findsOneWidget);
      expect(find.textContaining('Is it'), findsNothing);
      expect(find.textContaining('Closest we have is', findRichText: true),
          findsOneWidget);
      expect(find.textContaining('(41% similar)', findRichText: true),
          findsOneWidget);
      expect(find.text('See Fofo'), findsOneWidget);

      await tester.tap(find.text('Register this dog'));
      await tester.pumpAndSettle();
      expect(find.text('register page'), findsOneWidget);
    });

    testWidgets('an empty gallery is unknown, with no footnote',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(ScanOutcome.noMatch))));
      await tester.pumpAndSettle();
      expect(find.text('We don’t know this one yet'), findsOneWidget);
      expect(find.textContaining('Closest', findRichText: true), findsNothing);
    });

    testWidgets('candidates we could not load are not called unknown',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(const ScanResult(
        outcome: ScanOutcome.noMatch,
        serviceHadCandidates: true,
      ))));
      await tester.pumpAndSettle();
      expect(find.text('NOT LOADED'), findsOneWidget);
      expect(find.text('Sorry, we couldn’t load the match'), findsOneWidget);
      expect(find.text('We don’t know this one yet'), findsNothing);
    });

    testWidgets('a rejected photo gets a stamp, Try again, and the extra action',
        (tester) async {
      _phone(tester);
      var resets = 0;
      await tester.pumpWidget(_app(_view(
        const ScanResult(
          outcome: ScanOutcome.rejected,
          rejectionReason: RejectionReason.noDog,
        ),
        onReset: () => resets++,
        extra: TextButton(onPressed: () {}, child: const Text('Check it anyway')),
      )));
      await tester.pumpAndSettle();

      expect(find.text('NO DOG FOUND'), findsOneWidget);
      expect(find.text('We can’t see a dog'), findsOneWidget);
      expect(find.text('Check it anyway'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(resets, 1);
    });

    testWidgets('blurry and far away get their own stamp and tip',
        (tester) async {
      _phone(tester);
      for (final (reason, stamp, tip) in [
        (RejectionReason.tooBlurry, 'TOO BLURRY', 'Hold your phone steady'),
        (RejectionReason.tooSmall, 'TOO FAR AWAY', 'Get closer'),
      ]) {
        await tester.pumpWidget(_app(_view(
            ScanResult(outcome: ScanOutcome.rejected, rejectionReason: reason))));
        await tester.pumpAndSettle();
        expect(find.text(stamp), findsOneWidget);
        expect(find.textContaining(tip), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('several candidates hold at 1.5x text', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
        _view(_result(
          ScanOutcome.uncertain,
          dog: _fofo,
          score: 0.74,
          others: [ScanCandidate(dog: _bruno, score: 0.69)],
        )),
        textScale: 1.5,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the wait', () {
    testWidgets('the lines change over time and a slow wait says why',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(ScanWaitView(photo: _photo)));
      await tester.pump();
      expect(find.text('Looking for the dog…'), findsOneWidget);
      expect(find.text(ScanWaitView.coldLine), findsNothing);

      Future<void> at(int seconds, String line) async {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(line), findsOneWidget, reason: 'at ${seconds}s');
      }

      // One line at a time (S6): what is on screen is the newest one only.
      await tester.pump(const Duration(seconds: 1));
      if (kAiMatching) {
        await at(2, 'Reading their face and coat…');
        expect(find.text('Looking for the dog…'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        // Not before 4 s: a warm scan is back by then.
        expect(find.text(ScanWaitView.coldLine), findsNothing);
        await at(4, ScanWaitView.coldLine);
        await tester.pump(const Duration(seconds: 5));
        await at(10, 'Comparing with dogs we know…');
        await tester.pump(const Duration(seconds: 5));
        await at(16, 'Still checking…');
        await tester.pump(const Duration(seconds: 8));
      } else {
        // Round 7 matches nothing, so no line says it does (L8).
        await at(2, 'Finding the dogs around here…');
        expect(find.text('Looking for the dog…'), findsNothing);
        await tester.pump(const Duration(seconds: 7));
        await at(10, 'Still checking…');
        expect(find.text(ScanWaitView.coldLine), findsNothing);
        await tester.pump(const Duration(seconds: 14));
      }
      await at(25, ScanWaitView.slowLine);
      expect(find.text('Still checking…'), findsNothing);

      // Honest: nothing on screen counts up like a progress bar.
      expect(find.textContaining('%'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with Reduce Motion the words still change', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
          _app(ScanWaitView(photo: _photo), reduceMotion: true));
      await tester.pump();
      expect(find.text('Looking for the dog…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(
          find.text(kAiMatching
              ? 'Reading their face and coat…'
              : 'Finding the dogs around here…'),
          findsOneWidget);
      expect(find.text('Looking for the dog…'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the pack board slip', () {
    testWidgets('a meet shows what it earned', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(ScanResult(
        outcome: ScanOutcome.match,
        matchedDog: _fofo,
        score: 0.82,
        meet: const MeetSlip(dogId: 'k7qm2xab', points: 15, first: true),
      ))));
      await tester.pumpAndSettle();
      expect(find.text('+15'), findsOneWidget);
      expect(find.text('You’re the first to meet Fofo'), findsOneWidget);
    });

    testWidgets('met before or your own dog: no slip, just the result',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(
        _result(ScanOutcome.match, dog: _fofo, score: 0.82),
        onConfirmMeet: (_, _) async => null,
      )));
      await tester.pumpAndSettle();
      expect(find.textContaining('+'), findsNothing);
      expect(find.textContaining('Yes, it’s'), findsNothing);
    });

    testWidgets('"Yes, it’s Fofo" on an unsure scan makes it a meet',
        (tester) async {
      _phone(tester);
      final asked = <String>[];
      await tester.pumpWidget(_app(_view(
        _result(ScanOutcome.uncertain, dog: _fofo, score: 0.6),
        onConfirmMeet: (id, _) async {
          asked.add(id);
          return MeetSlip(dogId: id, points: 5, first: false);
        },
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, it’s Fofo'));
      await tester.pumpAndSettle();
      expect(asked, ['k7qm2xab']);
      expect(find.text('+5'), findsOneWidget);
      expect(find.text('You met Fofo'), findsOneWidget);
    });

    testWidgets('a confirmation that earns nothing just says thanks',
        (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(
        _result(ScanOutcome.uncertain, dog: _fofo, score: 0.6),
        onConfirmMeet: (_, _) async => null,
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, it’s Fofo'));
      await tester.pumpAndSettle();
      expect(find.text('Thanks. No points for this one.'), findsOneWidget);
    });

    testWidgets('a gallery scan does not ask', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
          _view(_result(ScanOutcome.uncertain, dog: _fofo, score: 0.6))));
      await tester.pumpAndSettle();
      expect(find.textContaining('Yes, it’s'), findsNothing);
    });
  });

  group('"Is this Fofo?" (ADR-0036)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('no receipt, no question', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(
          _result(ScanOutcome.match, dog: _fofo, score: 0.91))));
      await tester.pumpAndSettle();
      expect(find.text('Is this Fofo?'), findsNothing);
    });

    testWidgets('No is saved without the note and thanks', (tester) async {
      _phone(tester);
      final repo = FakeConfirmationRepository();
      await tester.pumpWidget(_app(
        _view(_result(ScanOutcome.match,
            dog: _fofo, score: 0.91, scanId: 'no-1')),
        confirmations: repo,
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('No'));
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();

      expect(find.text('Before you say yes'), findsNothing);
      expect(repo.answers.single.yes, isFalse);
      expect(repo.answers.single.scanId, 'no-1');
      expect(find.text('Thanks for telling us.'), findsOneWidget);
      expect(find.text('Is this Fofo?'), findsNothing);
    });

    testWidgets('the first Yes explains, then is the meet on an unsure scan',
        (tester) async {
      _phone(tester);
      final repo = FakeConfirmationRepository();
      final met = <String>[];
      await tester.pumpWidget(_app(
        _view(
          _result(ScanOutcome.uncertain,
              dog: _fofo, score: 0.7, scanId: 'yes-1'),
          onConfirmMeet: (id, _) async {
            met.add(id);
            return null;
          },
        ),
        confirmations: repo,
      ));
      await tester.pumpAndSettle();
      // One question, not the old meet button beside it.
      expect(find.text('Is this Fofo?'), findsOneWidget);
      expect(find.text('Yes, it’s Fofo'), findsNothing);

      await tester.ensureVisible(find.text('Yes'));
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(find.text('Before you say yes'), findsOneWidget);
      expect(repo.answers, isEmpty);

      await tester.tap(find.text('Yes, it’s Fofo'));
      await tester.pumpAndSettle();
      expect(repo.answers.single.yes, isTrue);
      expect(repo.answers.single.dogId, _fofo.id);
      expect(met, [_fofo.id]);
      // Fofo is alice's: Snoutbook reviews it first.
      expect(find.text('Thanks. Sent for review.'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('confirmNoteSeen'), isTrue);
    });

    testWidgets('Cancel on the note saves nothing', (tester) async {
      _phone(tester);
      final repo = FakeConfirmationRepository();
      await tester.pumpWidget(_app(
        _view(_result(ScanOutcome.match,
            dog: _fofo, score: 0.91, scanId: 'cancel-1')),
        confirmations: repo,
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Yes'));
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.answers, isEmpty);
      expect(find.text('Is this Fofo?'), findsOneWidget);
    });

    testWidgets('a refused write says so and can be tried again',
        (tester) async {
      _phone(tester);
      SharedPreferences.setMockInitialValues({'confirmNoteSeen': true});
      final repo = FakeConfirmationRepository(fail: true);
      await tester.pumpWidget(_app(
        _view(_result(ScanOutcome.match,
            dog: _fofo, score: 0.91, scanId: 'fail-1')),
        confirmations: repo,
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Yes'));
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
      expect(find.text('Before you say yes'), findsNothing);
      expect(find.text('Couldn’t save that.'), findsOneWidget);
      expect(find.text('Is this Fofo?'), findsOneWidget);
    });

    testWidgets('several candidates ask about the top one', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_view(_result(
        ScanOutcome.uncertain,
        dog: _fofo,
        score: 0.7,
        scanId: 'several-1',
        others: [
          ScanCandidate(dog: _bruno, score: 0.66),
          ScanCandidate(dog: _kaalu, score: 0.6),
        ],
      ))));
      await tester.pumpAndSettle();
      expect(find.text('Is this Fofo?'), findsOneWidget);
      expect(find.text('Is this Bruno?'), findsNothing);
    });
  });
}
