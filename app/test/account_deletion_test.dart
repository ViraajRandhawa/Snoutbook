import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pawid/data/account/account_deletion_repository.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/notifications/application/push_service.dart';
import 'package:pawid/features/settings/application/account_deletion_controller.dart';
import 'package:pawid/features/settings/presentation/delete_account_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthRetryableFetchException;

/// Records the order steps ran in and can be told to fail at a chosen step,
/// so "an interrupted deletion converges when retried" is a real assertion
/// rather than a hope (F014-AC3).
class _RecordingDeletionRepository implements AccountDeletionRepository {
  _RecordingDeletionRepository(this._auth, {this.failAt});

  final AuthRepository _auth;

  /// Step at which the first attempt throws. Cleared after it fires once.
  DeletionStep? failAt;

  final List<DeletionStep> completed = [];
  int attempts = 0;

  @override
  Future<void> deleteAccount({
    required String uid,
    void Function(DeletionStep step)? onProgress,
  }) async {
    attempts++;
    for (final step in DeletionStep.values) {
      if (failAt == step) {
        failAt = null;
        throw Exception('network blip at $step');
      }
      onProgress?.call(step);
      if (step == DeletionStep.authRecord) {
        // Mirrors the real repository: the Auth record is the last thing to go,
        // and it is the step that can demand a fresh login.
        await _auth.deleteAccount();
      }
      completed.add(step);
    }
  }
}

/// Signs out at the end like the Supabase repository, whose sign-out fires
/// Supabase's `signedOut` event while the deletion is still running.
class _SigningOutDeletionRepository implements AccountDeletionRepository {
  _SigningOutDeletionRepository(this.atEnd);

  final Future<void> Function() atEnd;

  @override
  Future<void> deleteAccount({
    required String uid,
    void Function(DeletionStep step)? onProgress,
  }) =>
      atEnd();
}

/// Shows one step for as long as the test looks at it.
class _StuckDeletion extends AccountDeletionController {
  _StuckDeletion(this._step);

  final DeletionStep _step;

  @override
  DeletionState build() => DeletionRunning(_step);
}

/// Push whose server never answers.
class _StuckPush extends PushService {
  _StuckPush() : super(null, () async => null);

  @override
  Future<void> forget() => Completer<void>().future;
}

class _NoopUserRepository implements UserRepository {
  @override
  Future<void> ensureProfile(AppUser user) async {}

  @override
  Future<String?> displayNameOf(String uid) async => null;

  @override
  Future<void> updateDisplayName(String uid, String displayName) async {}
}

ProviderContainer _container(
  FakeAuthRepository auth,
  AccountDeletionRepository deletion, {
  Stream<void>? sessionEnded,
  PushService? push,
}) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      if (sessionEnded != null)
        sessionEndedProvider.overrideWithValue(sessionEnded),
      userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
      accountDeletionRepositoryProvider.overrideWithValue(deletion),
      if (push != null) pushServiceProvider.overrideWithValue(push),
    ],
  );
  addTearDown(container.dispose);
  // The deletion state is autoDispose (M28): held here as the screen holds it.
  container.listen(accountDeletionControllerProvider, (_, _) {});
  return container;
}

void main() {
  group('deletion sequence', () {
    test('the Auth record is deleted last, after every data step', () async {
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      final repo = _RecordingDeletionRepository(auth);
      final container = _container(auth, repo);
      await container.read(authControllerProvider.future);

      await container
          .read(accountDeletionControllerProvider.notifier)
          .deleteAccount();

      // Order is the design: everything reversible before anything that isn't.
      expect(repo.completed, DeletionStep.values);
      expect(repo.completed.last, DeletionStep.authRecord);
      expect(auth.accountDeleted, isTrue);
      expect(
        container.read(accountDeletionControllerProvider),
        isA<DeletionDone>(),
      );
    });

    test('its own sign-out is not taken for a session the server ended (H8)',
        () async {
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      final ended = StreamController<void>.broadcast();
      addTearDown(ended.close);
      late ProviderContainer container;
      AppUser? during;
      final repo = _SigningOutDeletionRepository(() async {
        await auth.signOut();
        ended.add(null);
        await pumpEventQueue();
        during = container.read(authControllerProvider).value;
      });
      container = _container(auth, repo, sessionEnded: ended.stream);
      await container.read(authControllerProvider.future);

      await container
          .read(accountDeletionControllerProvider.notifier)
          .deleteAccount();

      expect(during?.uid, 'u1', reason: 'the deletion flow ends it itself');
      expect(container.read(accountDeletionControllerProvider),
          isA<DeletionDone>());
      expect(container.read(authControllerProvider).value, isNull);
    });

    testWidgets('push that never answers holds the sign-out for 5 s, no longer',
        (tester) async {
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      final container = _container(auth, _RecordingDeletionRepository(auth),
          push: _StuckPush());
      container.listen(authControllerProvider, (_, _) {});
      await tester.pump();

      var finished = false;
      unawaited(container
          .read(accountDeletionControllerProvider.notifier)
          .deleteAccount()
          .then((_) => finished = true));
      await tester.pump(const Duration(seconds: 4));
      expect(auth.accountDeleted, isTrue);
      expect(finished, isFalse);

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(finished, isTrue);
      expect(container.read(accountDeletionControllerProvider),
          isA<DeletionDone>());
      expect(container.read(authControllerProvider).value, isNull);
    });

    test('a failure mid-sequence is reported without deleting the account',
        () async {
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      final repo = _RecordingDeletionRepository(auth, failAt: DeletionStep.comments);
      final container = _container(auth, repo);
      await container.read(authControllerProvider.future);

      final notifier =
          container.read(accountDeletionControllerProvider.notifier);
      await notifier.deleteAccount();

      expect(container.read(accountDeletionControllerProvider),
          isA<DeletionFailed>());
      // The irreversible step must not have run.
      expect(auth.accountDeleted, isFalse);

      // Retrying converges — the point of an idempotent sequence.
      repo.completed.clear();
      await notifier.deleteAccount();
      expect(repo.completed, DeletionStep.values);
      expect(auth.accountDeleted, isTrue);
    });

    test('offline: says it could not connect, not that a deletion is half done (sb43)',
        () async {
      for (final error in <Object>[
        http.ClientException('no route to host'),
        TimeoutException('slow'),
        AuthRetryableFetchException(),
      ]) {
        final container = ProviderContainer(overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository(
              initialUser: const AppUser(uid: 'u1', displayName: 'Asha'))),
          userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
          accountDeletionRepositoryProvider.overrideWithValue(
              _SigningOutDeletionRepository(() async => throw error)),
        ]);
        addTearDown(container.dispose);
        await container.read(authControllerProvider.future);
        await container.read(accountDeletionControllerProvider.notifier).deleteAccount();
        final state = container.read(accountDeletionControllerProvider);
        expect(state, isA<DeletionFailed>());
        expect((state as DeletionFailed).message, contains('couldn’t connect'));
        expect(state.message, isNot(contains('continue where it stopped')));
      }
    });

    test('a stale session asks for re-auth, then finishes on retry', () async {
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      )..requiresRecentLoginOnce = true;
      final repo = _RecordingDeletionRepository(auth);
      final container = _container(auth, repo);
      await container.read(authControllerProvider.future);

      final notifier =
          container.read(accountDeletionControllerProvider.notifier);
      await notifier.deleteAccount();

      expect(container.read(accountDeletionControllerProvider),
          isA<DeletionNeedsReauth>());
      expect(auth.accountDeleted, isFalse,
          reason: 'the account survives until identity is re-proven');

      await notifier.reauthenticate(password: 'hunter22');

      expect(auth.accountDeleted, isTrue);
      expect(repo.attempts, 2, reason: 'the sequence is re-run, not resumed blindly');
    });
  });

  group('delete-account screen', () {
    /// The explanation is long by design, so on a default 800px test surface
    /// the confirm field and button are below the fold and never get built.
    /// A tall viewport renders the whole screen at once.
    void tallSurface(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    Widget wrap(FakeAuthRepository auth, AccountDeletionRepository deletion) {
      return ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
          accountDeletionRepositoryProvider.overrideWithValue(deletion),
        ],
        child: const MaterialApp(home: DeleteAccountScreen()),
      );
    }

    testWidgets('says what survives BEFORE anything can be confirmed',
        (tester) async {
      tallSurface(tester);
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      await tester.pumpWidget(wrap(auth, _RecordingDeletionRepository(auth)));
      await tester.pumpAndSettle();

      // AC2: dog persistence is stated up front, not discovered afterwards.
      expect(find.textContaining('The dogs you registered stay'), findsOneWidget);
      expect(find.textContaining('Registered by a neighbor'), findsOneWidget);
      // Comments go entirely (F-016), so they are listed as deleted.
      expect(find.textContaining('Your comments.'), findsOneWidget);
      // And the irreversibility of freezing those dogs is not hidden.
      expect(find.textContaining('nobody can edit them'), findsOneWidget);
    });

    testWidgets('lists what the deletion really removes, and no scan history',
        (tester) async {
      tallSurface(tester);
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      await tester.pumpWidget(wrap(auth, _RecordingDeletionRepository(auth)));
      await tester.pumpAndSettle();

      for (final part in const [
        'Your sign-in.',
        'display name, block list and 18+ confirmation',
        'Your map pins.',
        'Comment deleted.',
        'pack board score, and the list of dogs you met and added',
        'answers about scans, and the pictures kept with them',
        'ask Apple to cut the link',
        'kept for 24 hours after its scan',
        'An open report',
        'archive or delete it first',
      ]) {
        expect(find.textContaining(part), findsOneWidget, reason: part);
      }
      // The app never wrote a scan history, so it can't promise to delete one.
      expect(find.textContaining('scan history'), findsNothing);
      for (final step in DeletionStep.values) {
        expect(step.label, isNot(contains('scan history')));
      }
    });

    testWidgets('fits a 320 px phone at large text, down to the last button',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      await tester.pumpWidget(wrap(auth, _RecordingDeletionRepository(auth)));
      await tester.pumpAndSettle();
      // An overflow fails the test by itself.
      await tester.scrollUntilVisible(
        find.text('Keep my account'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Keep my account').hitTestable(), findsOneWidget);
    });

    testWidgets('every step of the deletion fits a 320 px phone at large text',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      for (final step in DeletionStep.values) {
        await tester.pumpWidget(ProviderScope(
          key: ValueKey(step),
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            accountDeletionControllerProvider
                .overrideWith(() => _StuckDeletion(step)),
          ],
          child: const MaterialApp(home: DeleteAccountScreen()),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: step.label);
        final box = tester.getRect(find.text(step.label));
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
      }
    });

    testWidgets('the delete button stays disabled until DELETE is typed',
        (tester) async {
      tallSurface(tester);
      final auth = FakeAuthRepository(
        initialUser: const AppUser(uid: 'u1', displayName: 'Priya'),
      );
      final repo = _RecordingDeletionRepository(auth);
      await tester.pumpWidget(wrap(auth, repo));
      await tester.pumpAndSettle();

      final button = find.widgetWithText(FilledButton, 'Delete my account');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'delete me');
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNull,
          reason: 'close is not the same as confirmed');

      await tester.enterText(find.byType(TextField), 'DELETE');
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });
  });
}
