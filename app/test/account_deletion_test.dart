import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/account/account_deletion_repository.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/users/user_repository.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/settings/application/account_deletion_controller.dart';
import 'package:pawid/features/settings/presentation/delete_account_screen.dart';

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
  AccountDeletionRepository deletion,
) {
  final container = ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      userRepositoryProvider.overrideWithValue(_NoopUserRepository()),
      accountDeletionRepositoryProvider.overrideWithValue(deletion),
    ],
  );
  addTearDown(container.dispose);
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
      expect(find.textContaining('Registered by a neighbour'), findsOneWidget);
      // Comments go entirely (F-016), so they are listed as deleted.
      expect(find.text('Your comments.'), findsOneWidget);
      // And the irreversibility of freezing those dogs is not hidden.
      expect(find.textContaining('nobody can edit them'), findsOneWidget);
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
