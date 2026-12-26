import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/core/widgets/pencil_switch.dart';
import 'package:pawid/core/location/scan_place.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/scan/application/training_choice.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../fakes/fake_comments_repository.dart';
import '../../fakes/fake_confirmation_repository.dart';
import '../../fakes/spoken.dart';

// A 1x1 PNG, so the photo decodes like a real one.
final _photo = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

Dog _dog(String id, String name, {String status = 'active'}) => Dog(
      id: id,
      name: name,
      status: status,
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'unsure',
      temperamentTags: const [],
      registeredBy: 'alice',
      areaLabel: 'Besant Nagar',
    );

final _bruno = _dog('b', 'Bruno');
final _sheru = _dog('s', 'Sheru');

/// A phone fix exact enough to show the area's dogs (round 7).
const _here = ScanPlace(lat: 12.97, lon: 77.59, accuracyMetres: 20, fromPhone: true);

PickRound _round({
  List<Dog>? options,
  String? top = 'b',
  bool ticket = true,
  ScanPlace? place,
  bool complete = true,
  bool someUnread = false,
  Map<String, VisualScore> area = const {
    'b': (score: 0.83, breedAgreement: null),
    's': (score: 0.41, breedAgreement: null),
  },
  Map<String, OfferRow> rows = const {},
  Map<String, double> metres = const {},
  Future<ConfirmationTicket?>? ticketLater,
}) =>
    PickRound(
      offer: PickOffer(
        area: area,
        rows: rows,
        candidates: const [],
        modelId: 'm1',
        topDogId: top,
        topScore: top == null ? null : 0.83,
        ticket: ticket
            ? ConfirmationTicket(
                scanId: 'scan1',
                crop: _photo,
                breedTop3: const [],
                pipelineVersion: 'p',
              )
            : null,
      ),
      options: options ?? [_bruno, _sheru],
      topName: top == null ? null : 'Bruno',
      place: place,
      complete: complete,
      someUnread: someUnread,
      metres: metres,
      ticketLater: ticketLater,
    );

/// What Snoutbook has on file now. An id that isn't there is gone.
class _Dogs implements DogRepository {
  final now = {'b': _bruno, 's': _sheru};

  @override
  Future<Dog?> getDog(String dogId) async => now[dogId];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}


void main() {
  late FakeConfirmationRepository repo;
  late ProviderContainer container;
  late List<String> met;
  late List<String> undone;
  late _Dogs dogs;
  late Future<bool> Function(String scanId) undo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = FakeConfirmationRepository();
    met = [];
    undone = [];
    dogs = _Dogs();
    // The server takes the pick back: its confirmation is gone.
    undo = (scanId) async {
      undone.add(scanId);
      repo.picks.removeWhere((p) => p.scanId == scanId);
      return true;
    };
  });

  Future<void> show(
    WidgetTester tester,
    PickRound round, {
    bool camera = true,
    DateTime? takenAt,
    double textScale = 1,
    bool reduceMotion = false,
    Future<MeetSlip?>? meet,
    Future<SharedPreferences> Function()? store,
  }) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(390 * 3, 1600 * 3);
    addTearDown(tester.view.reset);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          body: ScanResultView(
            photo: _photo,
            takenAt: takenAt,
            result: ScanResult(outcome: ScanOutcome.noMatch, round: round),
            onReset: () {},
            // Round 7: a camera pick is counted through onConfirmPick.
            onConfirmPick: camera
                ? (id, _) async {
                    met.add(id);
                    final slip = meet != null
                        ? await meet
                        : MeetSlip(dogId: id, points: 10, first: false);
                    return (meet: slip, dog: null);
                  }
                : null,
          ),
        ),
      ),
      GoRoute(
        path: '/register',
        builder: (_, _) => const Scaffold(body: Text('register page')),
      ),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository(
          initialUser: const AppUser(uid: 'me', displayName: 'Meera Iyer'),
        )),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
        confirmationRepositoryProvider.overrideWithValue(repo),
        dogRepositoryProvider.overrideWithValue(dogs),
        undoPickProvider.overrideWithValue((id) => undo(id)),
        if (store != null) trainingStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp.router(
        theme: buildDarkTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(
        tester.element(find.byType(ScanResultView)));
  }

  Finder option(String name) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == name);

  /// A tap on a dog is the pick (round 8).
  Future<void> pick(WidgetTester tester, String name) async {
    await tester.ensureVisible(option(name));
    await tester.tap(option(name));
    await tester.pumpAndSettle();
  }

  Future<void> notIt(WidgetTester tester, String name) async {
    await tester.ensureVisible(find.text('Not $name?'));
    await tester.tap(find.text('Not $name?'));
    await tester.pumpAndSettle();
  }

  testWidgets('before the pick nothing says what Snoutbook thinks',
      (tester) async {
    await show(tester, _round());
    expect(find.text('Which dog?'), findsOneWidget);
    expect(find.text('Bruno'), findsOneWidget);
    expect(find.text('Sheru'), findsOneWidget);
    expect(option('New dog'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining(RegExp('best match', caseSensitive: false)),
        findsNothing);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
    expect(repo.picks, isEmpty);
  });

  testWidgets('the question, a failed save and the picked dog are announced',
      (tester) async {
    final semantics = tester.ensureSemantics();
    repo.pickError = StateError('permission-denied');
    await show(tester, _round());
    expect(announced(tester), ['Which dog?']);
    expect(unmarkedButtons(tester), isEmpty);
    await pick(tester, 'Bruno');
    expect(announced(tester), contains('Couldn’t save that. Try again.'));

    repo.pickError = null;
    await pick(tester, 'Bruno');
    expect(announced(tester), contains('Bruno'));
    expect(unmarkedButtons(tester), isEmpty);
    semantics.dispose();
  });

  // The service's own words: a minute or a day, only it knows (#274).
  testWidgets('over the scan limit: said before the pick, and after (sb47)',
      (tester) async {
    final late = Completer<ConfirmationTicket?>();
    await show(tester, _round(ticket: false, ticketLater: late.future));
    late.completeError(const ScanLimitException('Try again tomorrow.'));
    await tester.pumpAndSettle();
    expect(find.text('This scan won’t count. Try again tomorrow.'),
        findsOneWidget);
    expect(find.text('Bruno'), findsOneWidget);
    await tester.tap(find.text('Bruno'));
    await tester.pumpAndSettle();
    expect(find.textContaining('doesn’t count. Try again tomorrow.'),
        findsOneWidget);
    expect(find.textContaining('in a few minutes'), findsNothing);
  });

  testWidgets('no area on the dogs: it would single out one from elsewhere',
      (tester) async {
    await show(tester, _round());
    expect(find.textContaining('Besant Nagar'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Besant Nagar')), findsNothing);
  });

  testWidgets('each pinned dog says how far its pin is', (tester) async {
    await show(tester, _round(metres: const {'b': 123}));
    expect(find.text('120 M'), findsOneWidget);
    expect(find.textContaining(' KM'), findsNothing, reason: 'Sheru: no pin');
  });

  test('distances: rounded to 10 m, never 0, km past a kilometre', () {
    expect(distanceTag(0), '10 M');
    expect(distanceTag(4), '10 M');
    expect(distanceTag(995), '1000 M');
    expect(distanceTag(1234), '1.2 KM');
    expect(distanceTag(12345), '12 KM');
  });

  testWidgets('a tap is the pick: saved, counted, its points shown',
      (tester) async {
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(repo.picks.single, (dogId: 'b', scanId: 'scan1'));
    expect(repo.trainingOks, [true], reason: 'on by default');
    expect(met, ['b']);
    expect(find.text('+10'), findsOneWidget);
    expect(find.text('Not Bruno?'), findsOneWidget);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
    expect(find.textContaining('Snoutbook thought'), findsNothing);
  });

  testWidgets('no note and no switch on the pick: they are in Settings',
      (tester) async {
    await show(tester, _round());
    expect(find.byType(PencilSwitch), findsNothing);
    await pick(tester, 'Bruno');
    expect(find.textContaining('Before your first pick'), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(repo.picks, hasLength(1));
  });

  testWidgets('"off" in Settings travels with the pick', (tester) async {
    SharedPreferences.setMockInitialValues({trainingChoiceKey('me'): false});
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(repo.trainingOks, [false]);
  });

  testWidgets('tapping twice saves once', (tester) async {
    final meet = Completer<MeetSlip?>();
    await show(tester, _round(), meet: meet.future);
    await tester.tap(option('Bruno'));
    await tester.pump();
    await tester.tap(option('Sheru'), warnIfMissed: false);
    await tester.pump();
    meet.complete(const MeetSlip(dogId: 'b', points: 10, first: false));
    await tester.pumpAndSettle();
    expect(repo.picks, hasLength(1));
    expect(met, ['b']);
  });

  testWidgets('saved on an earlier try: goes on, already counted',
      (tester) async {
    repo.pickError = const AlreadyPicked(dogId: 'b', trainingOk: true);
    await show(tester, _round(), meet: Future.value());
    await pick(tester, 'Bruno');
    expect(met, ['b']);
    expect(find.text('ALREADY COUNTED'), findsOneWidget);
  });

  testWidgets('a meet with nothing in it says already counted',
      (tester) async {
    await show(tester, _round(), meet: Future.value());
    await pick(tester, 'Bruno');
    expect(find.text('ALREADY COUNTED'), findsOneWidget);
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('saved as another dog on an earlier try: says which, no meet',
      (tester) async {
    repo.pickError = const AlreadyPicked(dogId: 's', trainingOk: false);
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(find.text('This scan is already saved as Sheru.'), findsOneWidget);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('saved as a new dog on an earlier try: says so', (tester) async {
    repo.pickError = const AlreadyPicked(dogId: null, trainingOk: false);
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(find.text('This scan is already saved as a new dog.'),
        findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('a meet that takes too long does not hold up the saved pick',
      (tester) async {
    final meet = Completer<MeetSlip?>();
    await show(tester, _round(), meet: meet.future);
    await tester.tap(option('Bruno'));
    await tester.pump();
    await tester.pump(kMeetTimeout + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(repo.picks, hasLength(1));
    expect(find.text('Bruno'), findsWidgets);
    expect(find.byKey(const Key('pick-points')), findsNothing);

    meet.complete(const MeetSlip(dogId: 'b', points: 15, first: true));
    await tester.pumpAndSettle();
    expect(find.text('+15'), findsOneWidget);
  });

  testWidgets('a meet that fails late stays quiet', (tester) async {
    final meet = Completer<MeetSlip?>();
    await show(tester, _round(), meet: meet.future);
    await tester.tap(option('Bruno'));
    await tester.pump();
    await tester.pump(kMeetTimeout + const Duration(seconds: 1));
    meet.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pick-points')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (what, now) in [
    ('deleted', null),
    ('archived', _dog('b', 'Bruno', status: 'archived')),
  ]) {
    testWidgets('a dog $what since the scan is said to be gone and drops out',
        (tester) async {
      repo.pickError = StateError('permission-denied');
      if (now == null) {
        dogs.now.remove('b');
      } else {
        dogs.now['b'] = now;
      }
      await show(tester, _round());
      await pick(tester, 'Bruno');
      expect(find.text('Bruno is no longer on Snoutbook.'), findsOneWidget);
      expect(option('Bruno'), findsNothing);
      expect(option('Sheru'), findsOneWidget);

      repo.pickError = null;
      await pick(tester, 'Sheru');
      expect(repo.picks.single.dogId, 's');
    });
  }

  testWidgets('the only dog is gone: says so above Register', (tester) async {
    repo.pickError = StateError('permission-denied');
    dogs.now.remove('b');
    await show(tester, _round(options: [_bruno]));
    await pick(tester, 'Bruno');
    expect(find.text('Bruno is no longer on Snoutbook.'), findsOneWidget);
    expect(find.text('Register this dog'), findsOneWidget);
  });

  testWidgets('dogs that could not be read do not look like no dogs',
      (tester) async {
    await show(tester, _round(options: const [], complete: false, place: _here));
    expect(find.text('No dogs we can show here'), findsOneWidget);
    expect(find.text('No dogs on file here'), findsNothing);
    expect(find.textContaining('that we can’t show'), findsOneWidget);
  });

  for (final (what, area, rows) in <(String, Map<String, VisualScore>,
      Map<String, OfferRow>)>[
    ('a dog of the area', const {'b': (score: null, breedAgreement: null)}, const {}),
    ('a row', const {}, const {'b': (score: 0.6, rank: 0, breedAgreement: null)}),
  ]) {
    testWidgets('$what that is not offered does not look like no dogs',
        (tester) async {
      await show(
          tester, _round(options: const [], area: area, rows: rows, place: _here));
      expect(find.text('No dogs we can show here'), findsOneWidget);
      expect(find.text('No dogs on file here'), findsNothing);
      await tester.tap(find.text('Register this dog'));
      await tester.pumpAndSettle();
      expect(find.text('register page'), findsOneWidget);
    });
  }

  testWidgets('a fix vaguer than a street sets no pin', (tester) async {
    await show(
      tester,
      _round(
        options: const [],
        place: const ScanPlace(
            lat: 12.97, lon: 77.59, accuracyMetres: 300, fromPhone: true),
      ),
    );
    await tester.tap(find.text('Register this dog'));
    await tester.pumpAndSettle();
    final prefill = container.read(addDogPrefillProvider)!;
    expect(prefill.cell, isNull);
    expect(prefill.source, isNull);
  });

  testWidgets('a gallery photo is picked but not met', (tester) async {
    await show(tester, _round(), camera: false);
    await pick(tester, 'Bruno');
    expect(repo.picks, hasLength(1));
    expect(met, isEmpty);
    expect(find.byKey(const Key('pick-points')), findsNothing);
  });

  testWidgets('no picks left today: the reveal, no meet, no more points',
      (tester) async {
    repo.pickError = const QuotaUsedUp();
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(met, isEmpty);
    expect(find.text('NO MORE POINTS TODAY'), findsOneWidget);
    expect(find.text('Not Bruno?'), findsNothing, reason: 'nothing to undo');
  });

  testWidgets('with six dogs a failed save is said on the screen, and no dog '
      'moves (sb52)', (tester) async {
    final semantics = tester.ensureSemantics();
    repo.pickError = StateError('permission-denied');
    await show(
        tester,
        _round(options: [
          _dog('b', 'Bruno'),
          _dog('s', 'Sheru'),
          for (final n in ['Moti', 'Kaalu', 'Rani', 'Tiger']) _dog(n, n),
        ]));
    // An iPhone 14, less the menu: the first dog is in sight, the last isn't.
    tester.view.physicalSize = const Size(390 * 3, 720 * 3);
    await tester.pumpAndSettle();
    expect(find.text('Bruno').hitTestable(), findsOneWidget);
    expect(find.text('Scan again').hitTestable(), findsNothing);
    final before = tester.getTopLeft(find.text('Bruno'));
    await tester.tap(find.text('Bruno'));
    await tester.pumpAndSettle();

    const words = 'Couldn’t save that. Try again.';
    expect(find.text(words).hitTestable(), findsOneWidget);
    expect(announced(tester), contains(words));
    expect(tester.getTopLeft(find.text('Bruno')), before);
    semantics.dispose();
  });

  testWidgets('a failed save stays, says so, and records no meet',
      (tester) async {
    repo.pickError = StateError('permission-denied');
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(find.text('Couldn’t save that. Try again.'), findsOneWidget);
    expect(find.text('Which dog?'), findsOneWidget);
    expect(met, isEmpty);

    repo.pickError = null;
    await pick(tester, 'Bruno');
    expect(met, ['b']);
  });

  testWidgets('a scan too old to save says so, not "try again" (H6)',
      (tester) async {
    repo.pickError =
        const sb.PostgrestException(message: 'no open scan', code: '42501');
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(find.text('This scan can’t be saved any more. Scan again.'),
        findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('a slow save is told after 10 s, still lands, Scan again works (H7)',
      (tester) async {
    final hold = Completer<void>();
    repo.pickHold = hold.future;
    await show(tester, _round());
    await tester.ensureVisible(option('Bruno'));
    await tester.tap(option('Bruno'));
    await tester.pump();
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Scan again'))
            .onPressed,
        isNotNull);
    await tester.pump(kPickSlow + const Duration(seconds: 1));
    expect(find.text('Still saving. Check your connection.'), findsOneWidget);
    expect(met, isEmpty);

    // The save lands late: the pick and its meet go through as usual.
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Still saving. Check your connection.'), findsNothing);
    expect(repo.picks.single.dogId, 'b');
    expect(met, ['b']);
  });

  testWidgets('dogs may be missing: no Try again under a save on its way',
      (tester) async {
    final hold = Completer<void>();
    repo.pickHold = hold.future;
    await show(tester, _round(someUnread: true));
    VoidCallback? retry() => tester
        .widget<TextButton>(find.byKey(const Key('pick-retry')))
        .onPressed;
    expect(retry(), isNotNull);
    await tester.tap(option('Bruno'));
    await tester.pump();
    expect(retry(), isNull);
    hold.complete();
    await tester.pumpAndSettle();
    expect(repo.picks.single.dogId, 'b');
  });

  testWidgets('an expired session says sign in, not scan again (H6)',
      (tester) async {
    repo.pickError =
        const sb.PostgrestException(message: 'sign in first', code: '42501');
    await show(tester, _round());
    await pick(tester, 'Bruno');
    expect(find.textContaining('signed out'), findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('without a receipt the pick is shown and nothing saved',
      (tester) async {
    await show(tester, _round(ticket: false));
    await pick(tester, 'Bruno');
    expect(repo.picks, isEmpty);
    expect(met, isEmpty);
    expect(find.byKey(const Key('pick-points')), findsNothing);
    expect(find.text('Not Bruno?'), findsNothing);
  });

  group('Not {name}?', () {
    testWidgets('takes the pick back to the grid; the right dog counts',
        (tester) async {
      await show(tester, _round());
      await pick(tester, 'Bruno');
      await notIt(tester, 'Bruno');
      expect(undone, ['scan1']);
      expect(find.text('Which dog?'), findsOneWidget);
      expect(find.byKey(const Key('pick-points')), findsNothing);

      await pick(tester, 'Sheru');
      expect(repo.picks.single, (dogId: 's', scanId: 'scan1'));
      expect(met, ['b', 's']);
      expect(find.text('+10'), findsOneWidget);
      expect(find.text('Not Sheru?'), findsOneWidget);
    });

    testWidgets('too late: the pick stands and says so', (tester) async {
      undo = (id) async => false;
      await show(tester, _round());
      await pick(tester, 'Bruno');
      await notIt(tester, 'Bruno');
      expect(find.text('This pick can’t be changed any more.'), findsOneWidget);
      expect(find.text('Which dog?'), findsNothing);
      expect(find.text('+10'), findsOneWidget);
    });

    testWidgets('no connection: the pick stands, try again', (tester) async {
      undo = (id) async => throw StateError('offline');
      await show(tester, _round());
      await pick(tester, 'Bruno');
      await notIt(tester, 'Bruno');
      expect(find.text('Couldn’t reach Snoutbook. Try again.'), findsOneWidget);
      expect(find.text('Which dog?'), findsNothing);
    });

    testWidgets('a late meet after the undo is not shown', (tester) async {
      final meet = Completer<MeetSlip?>();
      await show(tester, _round(), meet: meet.future);
      await tester.tap(option('Bruno'));
      await tester.pump();
      await tester.pump(kMeetTimeout + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await notIt(tester, 'Bruno');
      meet.complete(const MeetSlip(dogId: 'b', points: 15, first: true));
      await tester.pumpAndSettle();
      expect(find.text('Which dog?'), findsOneWidget);
      expect(find.text('+15'), findsNothing);
    });
  });

  testWidgets('New dog: Add dog starts with the photo and the place',
      (tester) async {
    await show(tester, _round(place: ScanPlace.ofCell('tf343vr2')));
    await pick(tester, 'New dog');
    expect(repo.picks.single, (dogId: null, scanId: 'scan1'));
    expect(repo.trainingOks, [false], reason: '"none" never carries it');
    expect(met, isEmpty);
    expect(find.text('register page'), findsOneWidget);
    final prefill = container.read(addDogPrefillProvider)!;
    expect(prefill.photo, same(_photo));
    expect(prefill.cell, 'tf343vr2');
    expect(prefill.source, HomeSource.pin);
    expect(prefill.scanId, 'scan1');
  });

  testWidgets('New dog: Add dog is told when the camera took the photo, not '
      'when the scan answered (sb49)', (tester) async {
    // Failed in the street, tried again at home.
    final shutter = DateTime.now().subtract(const Duration(hours: 1));
    for (final takenAt in [shutter, null]) {
      await show(tester, _round(), camera: takenAt != null, takenAt: takenAt);
      await pick(tester, 'New dog');
      expect(container.read(addDogPrefillProvider)!.takenAt, takenAt);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a new dog that could not be saved is still added, unlinked',
      (tester) async {
    repo.pickError = StateError('offline');
    await show(tester, _round());
    await pick(tester, 'New dog');
    expect(find.text('register page'), findsOneWidget);
    final prefill = container.read(addDogPrefillProvider)!;
    expect(prefill.scanId, isNull);
    expect(prefill.cell, isNull);
  });

  testWidgets('nobody near: straight to adding the dog, recorded as none',
      (tester) async {
    await show(tester,
        _round(options: const [], top: null, area: const {}, place: _here));
    expect(find.text('No dogs on file here'), findsOneWidget);
    expect(find.text('Which dog?'), findsNothing);
    expect(repo.picks, isEmpty, reason: 'only on the tap');
    await tester.tap(find.text('Register this dog'));
    await tester.pumpAndSettle();
    expect(repo.picks.single.dogId, isNull);
    expect(find.text('register page'), findsOneWidget);
  });

  testWidgets('Reduce Motion: the same pick, nothing moves', (tester) async {
    await show(tester, _round(), reduceMotion: true);
    expect(
      tester
          .widgetList<Transform>(find.descendant(
              of: find.byType(ScanResultView), matching: find.byType(Transform)))
          .where((w) => w.transform.getTranslation().y != 0),
      isEmpty,
      reason: 'tiles fade in, they do not rise',
    );
    await pick(tester, 'Bruno');
    expect(find.text('+10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('six dogs at the largest text do not overflow', (tester) async {
    await show(
      tester,
      _round(
        options: [
          for (var i = 0; i < 6; i++) _dog('d$i', 'A rather long name $i'),
        ],
        metres: {for (var i = 0; i < 6; i++) 'd$i': 1500.0 * (i + 1)},
      ),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await pick(tester, 'A rather long name 5');
    expect(tester.takeException(), isNull);
  });
}
