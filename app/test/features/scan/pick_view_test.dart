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
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/features/register/application/register_wizard_controller.dart';
import 'package:pawid/features/scan/application/training_choice.dart';
import 'package:pawid/features/scan/presentation/scan_result_view.dart';
import 'package:pawid/features/settings/presentation/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/fake_comments_repository.dart';
import '../../fakes/fake_confirmation_repository.dart';

// A 1x1 PNG, so the photo decodes like a real one.
final _photo = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

Dog _dog(String id, String name) => Dog(
      id: id,
      name: name,
      status: 'active',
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

PickRound _round({
  List<Dog>? options,
  String? top = 'b',
  bool ticket = true,
  ScanPlace? place,
}) =>
    PickRound(
      offer: PickOffer(
        area: const {
          'b': (score: 0.83, breedAgreement: null),
          's': (score: 0.41, breedAgreement: null),
        },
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
    );

void main() {
  late FakeConfirmationRepository repo;
  late ProviderContainer container;
  late List<String> met;

  setUp(() {
    SharedPreferences.setMockInitialValues({'pickNoteSeen': true});
    repo = FakeConfirmationRepository();
    met = [];
  });

  Future<void> show(
    WidgetTester tester,
    PickRound round, {
    bool camera = true,
    double textScale = 1,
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
            onConfirmMeet: camera
                ? (id) async {
                    met.add(id);
                    return MeetSlip(dogId: id, points: 10, first: false);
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

  Finder option(String name) => find.byWidgetPredicate((w) =>
      w is Semantics &&
      (w.properties.label == name ||
          w.properties.label == '$name, Besant Nagar'));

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

  testWidgets('the same dog: saved, met, and the reveal agrees',
      (tester) async {
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(repo.picks.single, (dogId: 'b', scanId: 'scan1'));
    expect(met, ['b']);
    expect(find.text('Snoutbook guessed Bruno too.'), findsOneWidget);
    expect(find.text('Same dog as Snoutbook: 1 of 1'), findsOneWidget);
  });

  testWidgets('another dog: the reveal names the guess', (tester) async {
    repo.history.add(const PickRecord(dogId: 'b', topDogId: 'b'));
    await show(tester, _round());
    await pick(tester, 'Sheru', 'It’s Sheru');
    expect(repo.picks.single.dogId, 's');
    expect(met, ['s']);
    expect(find.text('Snoutbook guessed Bruno.'), findsOneWidget);
    expect(find.text('Same dog as Snoutbook: 1 of 2'), findsOneWidget);
  });

  testWidgets('a streak is shown from two', (tester) async {
    repo.history.add(const PickRecord(dogId: 'b', topDogId: 'b'));
    await show(tester, _round());
    await pick(tester, 'Bruno', 'It’s Bruno');
    expect(find.text('Same dog as Snoutbook: 2 of 2 · 2 in a row'),
        findsOneWidget);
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
    expect(find.text('Snoutbook guessed Bruno too.'), findsOneWidget);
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
    expect(find.text('Snoutbook guessed Bruno too.'), findsOneWidget);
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
    expect((await SharedPreferences.getInstance()).getBool(kPickNoteSeenKey),
        isTrue);
  });

  testWidgets('none of these: Add dog starts with the photo and the place',
      (tester) async {
    await show(tester, _round(place: ScanPlace.ofCell('tf343vr2')));
    await pick(tester, 'None of these', 'It’s none of these');
    expect(repo.picks.single, (dogId: null, scanId: 'scan1'));
    expect(met, isEmpty);
    expect(find.text('Snoutbook’s closest was Bruno.'), findsOneWidget);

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
    await show(tester, _round(options: const [], top: null));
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
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value!;

    testWidgets('off by default, and a pick works the same', (tester) async {
      await show(tester, _round());
      expect(checked(tester), isFalse);
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
      expect(met, ['b']);
      expect(find.text('Snoutbook guessed Bruno too.'), findsOneWidget);
    });

    testWidgets('turned on: it travels with the pick and is remembered',
        (tester) async {
      await show(tester, _round());
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [true]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(trainingChoiceKey('me')), isTrue);
    });

    testWidgets('remembered from last time, and turned off again',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {'pickNoteSeen': true, trainingChoiceKey('me'): true});
      await show(tester, _round());
      expect(checked(tester), isTrue);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await pick(tester, 'Bruno', 'It’s Bruno');
      expect(repo.trainingOks, [false]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(trainingChoiceKey('me')), isFalse);
    });

    testWidgets('someone else\'s yes on this phone is not mine',
        (tester) async {
      SharedPreferences.setMockInitialValues(
          {'pickNoteSeen': true, trainingChoiceKey('other'): true});
      await show(tester, _round());
      expect(checked(tester), isFalse);
    });

    testWidgets('not offered when nothing would be kept', (tester) async {
      await show(tester, _round(ticket: false));
      expect(find.byType(CheckboxListTile), findsNothing);
    });

    testWidgets('"none" never carries it', (tester) async {
      await show(tester, _round());
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await pick(tester, 'None of these', 'It’s none of these');
      expect(repo.trainingOks, [false]);
    });

    testWidgets('Settings turns it off', (tester) async {
      SharedPreferences.setMockInitialValues(
          {trainingChoiceKey('me'): true});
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
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(trainingChoiceKey('me')), isFalse);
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
