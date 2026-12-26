import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/comments/comments_repository.dart';
import 'package:pawid/data/comments/dog_comment.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/comments/presentation/dog_comments_section.dart';
import 'package:pawid/features/dog_profile/presentation/dog_profile_screen.dart';
import 'package:pawid/features/my_dogs/application/my_dogs_providers.dart';
import 'package:pawid/features/my_dogs/presentation/my_dogs_screen.dart';

import 'fakes/fake_comments_repository.dart';

/// Every read fails, as it does with no signal, until [offline] is false.
/// It throws an Exception, as the real one does: an Error is never retried.
class _Dogs implements DogRepository {
  bool offline = true;
  int reads = 0;

  @override
  Future<Dog?> getDog(String id) async {
    reads++;
    await hold?.future;
    if (offline || pageOffline) throw Exception('no signal');
    return page;
  }

  /// Only the page's own read fails; else it gives [page].
  bool pageOffline = false;

  /// While set, the page's read waits for it.
  Completer<void>? hold;
  Dog? page;

  /// [uid]'s own dogs, and a later answer of the same live read.
  List<Dog> own = const [];
  Stream<List<Dog>>? later;

  @override
  Stream<List<Dog>> watchMyDogs(String uid) async* {
    reads++;
    if (offline) throw Exception('no signal');
    yield own;
    if (later case final more?) yield* more;
  }

  int archiveReads = 0;

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) {
    archiveReads++;
    return Stream.value(const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Comments extends FakeCommentsRepository {
  bool offline = true;

  @override
  Stream<List<DogComment>> watchComments(String dogId) => offline
      ? Stream.error(Exception('no signal'))
      : super.watchComments(dogId);
}

Dog _bruno() => Dog.fromMap('a', {
      'name': 'Bruno',
      'registeredBy': 'me',
      'homeSource': HomeSource.pin,
    });

/// As in main.dart: no `retry:` here. A scope that turns the retries off
/// hides what these tests are for.
Widget _app(Widget home, {DogRepository? dogs, CommentsRepository? comments}) =>
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        currentUserProvider
            .overrideWithValue(const AppUser(uid: 'me', displayName: 'Asha')),
        dogRepositoryProvider.overrideWithValue(dogs ?? _Dogs()),
        commentsRepositoryProvider
            .overrideWithValue(comments ?? FakeCommentsRepository()),
        // There is no database here. It would throw an Exception, which is
        // retried, and a retry in the middle of a build breaks the test for
        // everything on a dog's page that uses it. An Error is never retried.
        firestoreProvider
            .overrideWith((_) => throw StateError('no database in this test')),
      ],
      child: MaterialApp(theme: buildLightTheme(), home: home),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets the keep-alive timers and any retry run out.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  // The database client has already tried four times over 7 s. Riverpod then
  // asked for all of that ten times more, behind grey blocks: almost two
  // minutes without a word.
  testWidgets('My dogs says so once the read has failed (sb47)',
      (tester) async {
    await tester.pumpWidget(_app(const MyDogsScreen()));
    await _settle(tester);
    expect(find.text('Sorry, we couldn’t load your dogs'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('My dogs: Try again reads the dogs again (sb47)',
      (tester) async {
    final dogs = _Dogs();
    await tester.pumpWidget(_app(const MyDogsScreen(), dogs: dogs));
    // Past every retry, so only the tap can bring the dogs.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    dogs.offline = false;
    final before = dogs.reads;
    final archive = dogs.archiveReads;
    await tester.tap(find.byKey(const Key('my-dogs-retry')));
    await _settle(tester);
    expect(dogs.reads, before + 1);
    // The same outage may have taken the Archive.
    expect(dogs.archiveReads, archive + 1);
    expect(find.text('No dogs yet'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('My dogs comes back by itself with the signal (sb47)',
      (tester) async {
    final dogs = _Dogs();
    await tester.pumpWidget(_app(const MyDogsScreen(), dogs: dogs));
    await _settle(tester);
    dogs.offline = false;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('No dogs yet'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('My dogs that could not be read again stay, and say so (sb47)',
      (tester) async {
    final later = StreamController<List<Dog>>();
    final dogs = _Dogs()
      ..offline = false
      ..own = [_bruno()]
      ..later = later.stream;
    await tester.pumpWidget(_app(const MyDogsScreen(), dogs: dogs));
    await _settle(tester);
    expect(find.byKey(const Key('my-dogs-retry')), findsNothing);
    dogs.offline = true;
    later.addError(Exception('no signal'));
    await _settle(tester);
    expect(find.text('Bruno'), findsOneWidget);
    expect(find.byKey(const Key('my-dogs-retry')), findsOneWidget);
    await _close(tester);
  });

  test('My dogs: a list that was read stays when a later read fails (sb47)',
      () async {
    final later = StreamController<List<Dog>>();
    final dogs = _Dogs()
      ..offline = false
      ..own = [_bruno()]
      ..later = later.stream;
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWithValue(const AppUser(uid: 'me', displayName: 'Asha')),
      dogRepositoryProvider.overrideWithValue(dogs),
    ]);
    addTearDown(container.dispose);
    container.listen(myDogsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(myDogsProvider).value, hasLength(1));
    later.addError(Exception('no signal'));
    await pumpEventQueue();
    expect(container.read(myDogsProvider), isA<AsyncData<List<Dog>>>());
    expect(container.read(myDogsProvider).value, hasLength(1));
  });

  test('My dogs: just signed in with no signal is not "no dogs" (sb47)',
      () async {
    AppUser? me;
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((_) => me),
      dogRepositoryProvider.overrideWithValue(_Dogs()),
    ]);
    addTearDown(container.dispose);
    container.listen(myDogsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(myDogsProvider).value, isEmpty);
    me = const AppUser(uid: 'me', displayName: 'Asha');
    container.invalidate(currentUserProvider);
    await pumpEventQueue();
    expect(container.read(myDogsProvider), isA<AsyncError<List<Dog>>>());
  });

  testWidgets('a dog’s page says so once the read has failed (sb47)',
      (tester) async {
    await tester.pumpWidget(_app(const DogProfileScreen(dogId: 'a')));
    await _settle(tester);
    expect(find.byKey(const Key('dog-retry')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a dog the lists hold stays on its page when the read fails '
      '(sb47)', (tester) async {
    // My dogs has loaded; then the signal goes and Bruno is tapped.
    final dogs = _Dogs()
      ..own = [_bruno()]
      ..pageOffline = true
      ..offline = false;
    await tester.pumpWidget(_app(
      Consumer(builder: (_, ref, _) {
        ref.watch(myDogsProvider);
        final dog = watchDogForPage(ref, 'a');
        return Text(dog.value?.name ?? (dog.hasError ? 'failed' : 'loading'));
      }),
      dogs: dogs,
    ));
    // Past every retry.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Bruno'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a page that could not be read again after an edit says so, '
      'also while Try again runs (sb47)', (tester) async {
    final dogs = _Dogs()
      ..offline = false
      ..page = _bruno();
    await tester
        .pumpWidget(_app(const DogProfileScreen(dogId: 'a'), dogs: dogs));
    await _settle(tester);
    final retry = find.byKey(const Key('dog-retry'));
    expect(retry, findsNothing);
    dogs.pageOffline = true;
    ProviderScope.containerOf(tester.element(find.byType(DogProfileScreen)))
        .invalidate(dogByIdProvider('a'));
    await _settle(tester);
    // The old copy would look as if the edit was lost.
    expect(retry, findsOneWidget);
    // Past every retry, then tapped with the signal still gone.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    dogs.hold = Completer<void>();
    await tester.tap(retry);
    await _settle(tester);
    expect(retry, findsOneWidget);
    dogs.pageOffline = false;
    dogs.hold!.complete();
    await _settle(tester);
    expect(retry, findsNothing);
    await _close(tester);
  });

  test('My dogs: the last account’s failure is not told to the next (sb47)',
      () async {
    AppUser? me = const AppUser(uid: 'a', displayName: 'Asha');
    final dogs = _Dogs();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((_) => me),
      dogRepositoryProvider.overrideWithValue(dogs),
    ]);
    addTearDown(container.dispose);
    final first = container.listen(myDogsProvider, (_, _) {});
    await pumpEventQueue();
    expect(container.read(myDogsProvider).hasError, isTrue);
    first.close();
    me = const AppUser(uid: 'b', displayName: 'Bela');
    container.invalidate(currentUserProvider);
    dogs.offline = false;
    expect(container.read(myDogsProvider), isA<AsyncLoading<List<Dog>>>());
  });

  testWidgets('comments that could not be read again stay, and say so (sb47)',
      (tester) async {
    final comments = _Comments()..offline = false;
    await tester.pumpWidget(_app(
      const Scaffold(
          body: SingleChildScrollView(child: DogCommentsSection(dogId: 'a'))),
      comments: comments,
    ));
    await _settle(tester);
    expect(find.text('No comments yet.'), findsOneWidget);
    comments.offline = true;
    ProviderScope.containerOf(tester.element(find.byType(DogCommentsSection)))
        .invalidate(dogCommentsProvider('a'));
    await _settle(tester);
    expect(find.text('No comments yet.'), findsOneWidget);
    expect(find.byKey(const Key('comments-retry')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('comments say so once the read has failed, with a Try again '
      '(sb47)', (tester) async {
    final comments = _Comments();
    await tester.pumpWidget(_app(
      const Scaffold(
          body: SingleChildScrollView(child: DogCommentsSection(dogId: 'a'))),
      comments: comments,
    ));
    await _settle(tester);
    final words = find.text('Sorry, we couldn’t load comments.');
    expect(words, findsOneWidget);
    expect(tester.getTopLeft(find.text('Try again')).dx,
        tester.getTopLeft(words).dx);
    // Past every retry, so only the tap can bring them.
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    comments.offline = false;
    await tester.tap(find.byKey(const Key('comments-retry')));
    await _settle(tester);
    expect(find.text('No comments yet.'), findsOneWidget);
    await _close(tester);
  });
}
