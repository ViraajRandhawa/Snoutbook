import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/confirmations/scan_confirmation.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/features/confirmations/presentation/sightings_review.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart'
    show dogByIdProvider;

import '../../fakes/fake_confirmation_repository.dart';

final _png = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

const _fofo = Dog(
  id: 'd1',
  name: 'Fofo',
  status: 'active',
  sex: 'male',
  ageBand: 'adult',
  earNotch: 'yes',
  collar: 'unsure',
  temperamentTags: [],
  registeredBy: 'me',
);

ScanConfirmation _c(String id, {double? breed, ConfirmationStatus? status}) =>
    ScanConfirmation(
      id: id,
      dogId: 'd1',
      status: status ?? ConfirmationStatus.pending,
      crop: _png,
      score: 0.734,
      breedAgreement: breed,
    );

Widget _app(Widget home, FakeConfirmationRepository repo) => ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'),
          ),
        ),
        confirmationRepositoryProvider.overrideWithValue(repo),
        dogByIdProvider.overrideWith((ref, id) async => _fofo),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(body: SingleChildScrollView(child: home)),
      ),
    );

/// No signal until [offline] is false. An Exception, as the real one: it is
/// retried.
class _NoSignal extends FakeConfirmationRepository {
  _NoSignal({List<ScanConfirmation>? toReview})
      : super(admin: true, toReview: toReview ?? [_c('a')]);

  bool offline = true;

  @override
  Stream<List<ScanConfirmation>> watchToReview() => offline
      ? Stream.error(Exception('no signal'))
      : super.watchToReview();
}

Widget _reviewPage(FakeConfirmationRepository repo) => ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            initialUser: const AppUser(uid: 'me', displayName: 'Me'),
          ),
        ),
        confirmationRepositoryProvider.overrideWithValue(repo),
        dogByIdProvider.overrideWith((ref, id) async => _fofo),
      ],
      child: MaterialApp(
          theme: buildLightTheme(), home: const SightingsReviewScreen()),
    );

void main() {
  testWidgets('sightings that could not be read say so at once, with a Try '
      'again (sb47)', (tester) async {
    final repo = _NoSignal();
    await tester.pumpWidget(_reviewPage(repo));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Couldn’t load these.'), findsOneWidget);
    // Past every retry, so only the tap can bring them.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    repo.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(SightingCard), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('sightings that could not be read again say so, not "Nothing to '
      'review." (sb47)', (tester) async {
    final repo = _NoSignal(toReview: const [])..offline = false;
    await tester.pumpWidget(_reviewPage(repo));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to review.'), findsOneWidget);
    repo.offline = true;
    ProviderScope.containerOf(tester.element(find.byType(SightingsReviewScreen)))
        .invalidate(toReviewProvider);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Nothing to review.'), findsNothing);
    expect(find.text('Couldn’t load these.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  group('who sees "Sightings to review"', () {
    testWidgets('not an owner, only the admin', (tester) async {
      await tester.pumpWidget(
          _app(const SightingsReviewRow(), FakeConfirmationRepository()));
      await tester.pumpAndSettle();
      expect(find.text('Sightings to review'), findsNothing);
    });

    testWidgets('the admin, with the count', (tester) async {
      await tester.pumpWidget(_app(
        const SightingsReviewRow(),
        FakeConfirmationRepository(admin: true, toReview: [_c('a'), _c('b')]),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Sightings to review'), findsOneWidget);
      expect(find.text('2 waiting'), findsOneWidget);
    });
  });

  group('the review screen', () {
    testWidgets('shows the match and breed, never who confirmed',
        (tester) async {
      final repo = FakeConfirmationRepository(
        admin: true,
        toReview: [_c('a', breed: 0.3)],
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository(
              initialUser: const AppUser(uid: 'me', displayName: 'Me'))),
          confirmationRepositoryProvider.overrideWithValue(repo),
          dogByIdProvider.overrideWith((ref, id) async => _fofo),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const SightingsReviewScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Is this Fofo?'), findsOneWidget);
      expect(find.text('Match 73% · Same breed'), findsOneWidget);

      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(repo.reviews, [('a', true)]);
      expect(find.text('Nothing to review.'), findsOneWidget);
    });

    testWidgets('Reject is recorded as a rejection', (tester) async {
      final repo = FakeConfirmationRepository(
        admin: true,
        toReview: [_c('a')],
      );
      await tester.pumpWidget(_app(
        SightingCard(item: _c('a')),
        repo,
      ));
      await tester.pumpAndSettle();
      expect(find.text('Match 73% · Breed unknown'), findsOneWidget);
      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();
      expect(repo.reviews, [('a', false)]);
    });
  });

  group('learned photos', () {
    testWidgets('hidden when there are none', (tester) async {
      await tester.pumpWidget(_app(
          const LearnedPhotosSection(dog: _fofo), FakeConfirmationRepository()));
      await tester.pumpAndSettle();
      expect(find.text('LEARNED PHOTOS'), findsNothing);
    });

    testWidgets('each picture and its Remove say which (sb47)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(
          const LearnedPhotosSection(dog: _fofo),
          FakeConfirmationRepository(learned: [
            _c('a', status: ConfirmationStatus.approved),
            _c('b', status: ConfirmationStatus.approved),
          ])));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Learned photo 2 of 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Remove learned photo 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Remove learned photo 2'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('Remove asks, then deletes', (tester) async {
      final repo = FakeConfirmationRepository(learned: [
        _c('a', status: ConfirmationStatus.approved),
        _c('b', status: ConfirmationStatus.approved),
      ]);
      await tester.pumpWidget(
          _app(const LearnedPhotosSection(dog: _fofo), repo));
      await tester.pumpAndSettle();
      expect(find.text('LEARNED PHOTOS'), findsOneWidget);
      expect(find.text('Remove'), findsNWidgets(2));

      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      expect(find.text('Remove this photo?'), findsOneWidget);
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(repo.removed, ['a']);
      expect(find.text('Remove'), findsOneWidget);
    });

    testWidgets('a removed photo leaves though no delete event comes (M20)',
        (tester) async {
      final repo = FakeConfirmationRepository(deletesUnseen: true, learned: [
        _c('a', status: ConfirmationStatus.approved),
        _c('b', status: ConfirmationStatus.approved),
      ]);
      await tester.pumpWidget(
          _app(const LearnedPhotosSection(dog: _fofo), repo));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(repo.removed, ['a']);
      expect(find.text('Remove'), findsOneWidget);
    });
  });
}
