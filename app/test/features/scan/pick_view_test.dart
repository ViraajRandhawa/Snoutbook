import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
import 'package:pawid/features/scan/application/pick_note_seen.dart';
import 'package:pawid/features/scan/application/training_choice.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/scan/presentation/training_choice_switch.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/fake_comments_repository.dart';
import '../../fakes/fake_confirmation_repository.dart';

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
  Map<String, VisualScore> area = const {
    'b': (score: 0.83, breedAgreement: null),
    's': (score: 0.41, breedAgreement: null),
  },
  Map<String, OfferRow> rows = const {},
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

/// This install's marks that the note was shown: gone after a restore.
class _Marks implements PickNoteMark {
  final seen = <String>{};
  bool broken = false;

  @override
  Future<bool> exists(String uid) async =>
      broken ? throw StateError('disk') : seen.contains(uid);

  @override
  Future<void> set(String uid) async {
    if (broken) throw StateError('disk');
    seen.add(uid);
  }
}

void main() {
  late _Marks marks;
  late FakeConfirmationRepository repo;
  late ProviderContainer container;
  late List<String> met;
  late _Dogs dogs;

  setUp(() {
    SharedPreferences.setMockInitialValues({pickNoteSeenKey('me'): true});
    marks = _Marks()..seen.addAll(['me', 'other']);
    repo = FakeConfirmationRepository();
    met = [];
    dogs = _Dogs();
  });

  Future<void> show(
    WidgetTester tester,
    PickRound round, {
    bool camera = true,
    double textScale = 1,
    Future<MeetSlip?>? meet,
    DogWeek? week,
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
            result: ScanResult(outcome: ScanOutcome.noMatch, round: round),
            onReset: () {},
            // Round 7: a camera pick is counted through onConfirmPick.
            onConfirmPick: camera
                ? (id) async {
                    met.add(id);
                    final slip = meet != null
                        ? await meet
                        : MeetSlip(dogId: id, points: 10, first: false);
                    return (meet: slip, dog: week);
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
          initialUser: const AppUser(uid: 'me', displayName: 'Me'),
        )),
        commentsRepositoryProvider.overrideWithValue(FakeCommentsRepository()),
        confirmationRepositoryProvider.overrideWithValue(repo),
        dogRepositoryProvider.overrideWithValue(dogs),
        pickNoteMarkProvider.overrideWithValue(marks),
        if (store != null) trainingStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp.router(
        theme: buildDarkTheme(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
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

  Future<void> pick(WidgetTester tester, String name, String button) async {
    await tester.tap(option(name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  testWidgets('before the pick nothing says what Snoutbook thinks',
      (tester) async {
    await show(tester, _round());
    expect(find.text('Which dog is this?'), findsOneWidget);
    expect(find.text('Bruno'), findsOneWidget);
    expect(find.text('Sheru'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining(RegExp('best match', caseSensitive: false)),
        findsNothing);
    expect(find.textContaining('Snoutbook guessed Bruno'), findsNothing);
    expect(repo.picks, isEmpty);
    final button =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Pick a dog'));
    expect(button.onPressed, isNull);
  });

  testWidgets('no area on the dogs: it would single out one from elsewhere',
      (tester) async {
    await show(tester, _round());
    expect(find.textContaining('Besant Nagar'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Besant Nagar')), findsNothing);
  });

  testWidgets('tapping twice asks once and saves once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await show(tester, _round());
    await tester.tap(option('Bruno'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('It’s Bruno'));
    await tester.tap(find.text('It’s Bruno'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(PickNote), findsOneWidget);
    await tester.tap(find.text('Yes, it’s Bruno'));
    await tester.pumpAndSettle();
    expect(find.byType(PickNote), findsNothing);
    expect(repo.picks, hasLength(1));
    expect(met, ['b']);
  });

  testWidgets('someone else on this phone read the note, not me',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {pickNoteSeenKey('other'): true, 'pickNoteSeen': true});
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.byType(PickNote), findsOneWidget);
    expect(repo.picks, isEmpty);
  });

  testWidgets('the note from before teaching was on does not count as seen',
      (tester) async {
    SharedPreferences.setMockInitialValues({'pickNoteSeen.me': true});
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.byType(PickNote), findsOneWidget);
    expect(repo.picks, isEmpty);
  });

  testWidgets('saved on an earlier try: goes on to the meet', (tester) async {
    repo.pickError = const AlreadyPicked(dogId: 'b', trainingOk: true);
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(met, ['b']);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
    expect(find.textContaining('This pick was already saved'), findsOneWidget);
  });

  testWidgets('saved as another dog on an earlier try: says which, no meet',
      (tester) async {
    repo.pickError = const AlreadyPicked(dogId: 's', trainingOk: false);
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.text('This scan is already saved as Sheru.'), findsOneWidget);
    expect(find.text('Which dog is this?'), findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('saved as none on an earlier try: says so', (tester) async {
    repo.pickError = const AlreadyPicked(dogId: null, trainingOk: false);
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.text('This scan is already saved as “None of these”.'),
        findsOneWidget);
    expect(met, isEmpty);
  });

  testWidgets('a meet that takes too long does not hold up the saved pick',
      (tester) async {
    final meet = Completer<MeetSlip?>();
    await show(tester, _round(), meet: meet.future);
    await tester.tap(option('Bruno'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('It’s Bruno'));
    await tester.pump();
    await tester.pump(kMeetTimeout + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(repo.picks, hasLength(1));
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
    expect(find.byType(MeetSlipCard), findsNothing);

    meet.complete(const MeetSlip(dogId: 'b', points: 10, first: false));
    await tester.pumpAndSettle();
    expect(find.byType(MeetSlipCard), findsOneWidget);
  });

  testWidgets('a meet that fails late stays quiet', (tester) async {
    final meet = Completer<MeetSlip?>();
    await show(tester, _round(), meet: meet.future);
    await tester.tap(option('Bruno'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('It’s Bruno'));
    await tester.pump();
    await tester.pump(kMeetTimeout + const Duration(seconds: 1));
    meet.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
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
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(find.text('Bruno is no longer on Snoutbook.'), findsOneWidget);
      expect(option('Bruno'), findsNothing);
      expect(option('Sheru'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Pick a dog'))
              .onPressed,
          isNull);

      repo.pickError = null;
      await pick(tester, 'Sheru', 'It’s Sheru');
      expect(repo.picks.single.dogId, 's');
    });
  }

  testWidgets('the only dog is gone: says so above Add dog', (tester) async {
    repo.pickError = StateError('permission-denied');
    dogs.now.remove('b');
    await show(tester, _round(options: [_bruno]));
    await pick(tester, 'Bruno', 'It’s Bruno');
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

  testWidgets('the pick: saved, counted, and told by people, not the AI',
      (tester) async {
    await show(tester, _round(),
        week: const DogWeek(weekPickers: 3, firstThisWeek: false));
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(repo.picks.single, (dogId: 'b', scanId: 'scan1'));
    expect(met, ['b']);
    expect(find.text('3 others picked Bruno this week.'), findsOneWidget);
    expect(find.text('1 dog named'), findsOneWidget);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
  });

  testWidgets('first to spot this week', (tester) async {
    await show(tester, _round(),
        week: const DogWeek(weekPickers: 0, firstThisWeek: true));
    await pick(tester, 'Sheru', 'It’s Sheru');
    expect(met, ['s']);
    expect(find.text('You’re the first to spot Sheru this week.'),
        findsOneWidget);
  });

  testWidgets('the tally counts picks, and days in a row', (tester) async {
    repo.history.add(PickRecord(
        dogId: 'b',
        topDogId: 'b',
        at: DateTime.now().subtract(const Duration(days: 1))));
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.text('2 dogs named · 2 days in a row'), findsOneWidget);
  });

  testWidgets('a gallery photo is picked but not met', (tester) async {
    await show(tester, _round(), camera: false);
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(repo.picks, hasLength(1));
    expect(met, isEmpty);
  });

  testWidgets('no quota left: the reveal, no meet, no points', (tester) async {
    repo.pickError = const QuotaUsedUp();
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(met, isEmpty);
    expect(find.textContaining('isn’t saved'), findsOneWidget);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
  });

  testWidgets('a failed save stays, says so, and records no meet',
      (tester) async {
    repo.pickError = StateError('permission-denied');
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.text('Couldn’t save that. Try again.'), findsOneWidget);
    expect(find.text('Which dog is this?'), findsOneWidget);
    expect(met, isEmpty);

    repo.pickError = null;
    await tester.tap(find.text('It’s Bruno'));
    await tester.pumpAndSettle();
    expect(met, ['b']);
  });

  testWidgets('without a receipt the pick shows the guess and saves nothing',
      (tester) async {
    await show(tester, _round(ticket: false));
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(repo.picks, isEmpty);
    expect(met, isEmpty);
    expect(find.textContaining('Snoutbook guessed'), findsNothing);
  });

  testWidgets('the first pick explains itself; cancelling saves nothing',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.byType(PickNote), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.picks, isEmpty);
    expect(find.text('Which dog is this?'), findsOneWidget);

    await tester.tap(find.text('It’s Bruno'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, it’s Bruno'));
    await tester.pumpAndSettle();
    expect(repo.picks, hasLength(1));
    expect((await SharedPreferences.getInstance()).getBool(pickNoteSeenKey('me')),
        isTrue);
    expect(marks.seen, contains('me'));
  });

  group('after a restored backup', () {
    setUp(() => marks.seen.clear());

    testWidgets('the note is shown again, whatever the backup says',
        (tester) async {
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(find.byType(PickNote), findsOneWidget);
      expect(repo.picks, isEmpty);
      await tester.tap(find.text('Yes, it’s Bruno'));
      await tester.pumpAndSettle();
      expect(repo.picks, hasLength(1));
      expect(marks.seen, {'me'});
    });

    testWidgets('a restored "off" stays off, and the note shows it',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {pickNoteSeenKey('me'): true, trainingChoiceKey('me'): false});
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
      await tester.tap(find.text('Yes, it’s Bruno'));
      await tester.pumpAndSettle();
      expect(repo.trainingOks, [false]);
    });

    testWidgets('a mark without the stored note does not count either',
        (tester) async {
      marks.seen.add('me');
      SharedPreferences.setMockInitialValues({});
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(find.byType(PickNote), findsOneWidget);
    });

    testWidgets('a mark that can\'t be read or kept shows the note, and the '
        'pick still goes through', (tester) async {
      marks
        ..seen.add('me')
        ..broken = true;
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(find.byType(PickNote), findsOneWidget);
      await tester.tap(find.text('Yes, it’s Bruno'));
      await tester.pumpAndSettle();
      expect(repo.picks, hasLength(1));
    });
  });

  testWidgets('none of these: Add dog starts with the photo and the place',
      (tester) async {
    await show(tester, _round(place: ScanPlace.ofCell('tf343vr2')));
    await pick(tester, 'None of these', 'It’s none of these');
    expect(repo.picks.single, (dogId: null, scanId: 'scan1'));
    expect(met, isEmpty);
    expect(find.textContaining('closest'), findsNothing); // no AI lines

    await tester.tap(find.text('Register this dog'));
    await tester.pumpAndSettle();
    expect(find.text('register page'), findsOneWidget);
    final prefill = container.read(addDogPrefillProvider)!;
    expect(prefill.photo, same(_photo));
    expect(prefill.cell, 'tf343vr2');
    expect(prefill.source, HomeSource.pin);
    expect(prefill.scanId, 'scan1');
  });

  testWidgets('none that could not be saved still adds the dog, unlinked',
      (tester) async {
    repo.pickError = StateError('offline');
    await show(tester, _round());
    await pick(tester, 'None of these', 'It’s none of these');
    await tester.tap(find.text('Register this dog'));
    await tester.pumpAndSettle();
    final prefill = container.read(addDogPrefillProvider)!;
    expect(prefill.scanId, isNull);
    expect(prefill.cell, isNull);
  });

  testWidgets('nobody near: straight to adding the dog, recorded as none',
      (tester) async {
    await show(tester,
        _round(options: const [], top: null, area: const {}, place: _here));
    expect(find.text('No dogs on file here'), findsOneWidget);
    expect(find.text('Which dog is this?'), findsNothing);
    expect(repo.picks, isEmpty, reason: 'only on the tap');
    await tester.tap(find.text('Register this dog'));
    await tester.pumpAndSettle();
    expect(repo.picks.single.dogId, isNull);
    expect(find.text('register page'), findsOneWidget);
  });

  group('teaching Snoutbook', () {
    bool checked(WidgetTester tester) =>
        tester.widget<Switch>(find.byType(Switch)).value;

    Future<bool?> stored() async =>
        (await SharedPreferences.getInstance()).getBool(trainingChoiceKey('me'));

    testWidgets('on by default: it travels with the pick', (tester) async {
      await show(tester, _round());
      expect(checked(tester), isTrue);
      expect(find.text('Let my picks teach Snoutbook'), findsOneWidget);
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [true]);
    });

    testWidgets('unticked: remembered, and the pick works the same',
        (tester) async {
      await show(tester, _round());
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(checked(tester), isFalse);
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
      expect(await stored(), isFalse);
      expect(met, ['b']);
      expect(find.textContaining('Snoutbook guessed'), findsNothing);
    });

    testWidgets('an "off" from last time stays off', (tester) async {
      SharedPreferences.setMockInitialValues(
          {pickNoteSeenKey('me'): true, trainingChoiceKey('me'): false});
      await show(tester, _round());
      expect(checked(tester), isFalse);
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
    });

    testWidgets('turned on again: remembered', (tester) async {
      SharedPreferences.setMockInitialValues(
          {pickNoteSeenKey('me'): true, trainingChoiceKey('me'): false});
      await show(tester, _round());
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [true]);
      expect(await stored(), isTrue);
    });

    testWidgets('someone else\'s choice on this phone is not mine',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {pickNoteSeenKey('me'): true, trainingChoiceKey('other'): false});
      await show(tester, _round());
      expect(checked(tester), isTrue);
      final choice = container.read(trainingChoiceProvider.notifier);
      expect(choice.allows('me'), isTrue);
      expect(choice.allows('other'), isFalse);
    });

    testWidgets('a pick while the choice is loading never carries it',
        (tester) async {
      final loading = Completer<SharedPreferences>();
      await show(tester, _round(), store: () => loading.future);
      expect(checked(tester), isFalse);
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
      loading.complete(await SharedPreferences.getInstance());
      await tester.pumpAndSettle();
      expect(container.read(trainingChoiceProvider), isTrue);
    });

    testWidgets('unticked while the choice is loading stays off',
        (tester) async {
      final loading = Completer<SharedPreferences>();
      await show(tester, _round(), store: () => loading.future);
      final choice = container.read(trainingChoiceProvider.notifier);
      final done = choice.set(false);
      loading.complete(await SharedPreferences.getInstance());
      await tester.pumpAndSettle();
      expect(await done, isTrue);
      expect(checked(tester), isFalse);
      expect(await stored(), isFalse);
    });

    testWidgets('a choice that can\'t be read counts as off, and stays so',
        (tester) async {
      await show(tester, _round(), store: () async => throw StateError('disk'));
      expect(checked(tester), isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(checked(tester), isFalse);
      expect(find.text('Couldn’t save that. It stays off.'), findsOneWidget);
      // The message covers the button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
    });

    testWidgets('an "off" that can\'t be stored still counts now',
        (tester) async {
      var broken = false;
      await show(tester, _round(), store: () async {
        if (broken) throw StateError('disk');
        return SharedPreferences.getInstance();
      });
      broken = true;
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(checked(tester), isFalse);
      expect(find.textContaining('off until you close'), findsOneWidget);
    });

    testWidgets('the first pick says so before anything is sent',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.picks, isEmpty);
      expect(find.textContaining('unless you turn that off here'),
          findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
      await tester.tap(find.text('Yes, it’s Bruno'));
      await tester.pumpAndSettle();
      expect(repo.trainingOks, [true]);
    });

    testWidgets('turned off in the note: the first pick does not carry it',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await show(tester, _round());
      await pick(tester, 'Bruno', 'It’s Bruno');
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, it’s Bruno'));
      await tester.pumpAndSettle();
      expect(repo.trainingOks, [false]);
      expect(await stored(), isFalse);
    });

    testWidgets('not offered when nothing would be kept', (tester) async {
      await show(tester, _round(ticket: false));
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('"none" never carries it', (tester) async {
      await show(tester, _round());
      expect(checked(tester), isTrue);
      await pick(tester, 'None of these', 'It’s none of these');
      expect(repo.trainingOks, [false]);
    });

    testWidgets('Settings starts on and turns it off', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'),
          )),
        ],
        child: MaterialApp(
          theme: buildDarkTheme(),
          home: const Scaffold(body: TrainingChoiceSwitch()),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(await stored(), isFalse);
    });
  });

  testWidgets('six dogs at the largest text do not overflow', (tester) async {
    await show(
      tester,
      _round(options: [
        for (var i = 0; i < 6; i++) _dog('d$i', 'A rather long name $i'),
      ]),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  });
}
