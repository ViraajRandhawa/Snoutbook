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
    if (offline) throw Exception('no signal');
    return null;
  }

  @override
  Stream<List<Dog>> watchMyDogs(String uid) {
    reads++;
    return offline
        ? Stream.error(Exception('no signal'))
        : Stream.value(const []);
  }

  /// What the lists already hold.
  List<Dog> held = const [];

  @override
  Stream<List<Dog>> watchDogs() => Stream.value(held);

  @override
  Stream<List<Dog>> watchRemovedDogs(String uid) => Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Comments extends FakeCommentsRepository {
  @override
  Stream<List<DogComment>> watchComments(String dogId) =>
      Stream.error(Exception('no signal'));
}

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
    await tester.tap(find.byKey(const Key('my-dogs-retry')));
    await _settle(tester);
    expect(dogs.reads, before + 1);
    expect(find.text('No dogs yet'), findsOneWidget);
    await _close(tester);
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
    final dogs = _Dogs()
      ..held = [
        Dog.fromMap('a', {'name': 'Bruno', 'registeredBy': 'x'}),
      ];
    await tester.pumpWidget(_app(
      Consumer(builder: (_, ref, _) {
        ref.watch(dogsProvider);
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

  testWidgets('comments say so once the read has failed (sb47)',
      (tester) async {
    await tester.pumpWidget(_app(
      const Scaffold(
          body: SingleChildScrollView(child: DogCommentsSection(dogId: 'a'))),
      comments: _Comments(),
    ));
    await _settle(tester);
    expect(find.text('Sorry, we couldn’t load comments.'), findsOneWidget);
    await _close(tester);
  });
}
