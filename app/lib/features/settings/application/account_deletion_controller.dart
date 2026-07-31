import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/account/account_deletion_repository.dart';
import '../../../data/auth/auth_repository.dart';
import '../../auth/application/auth_controller.dart';

/// Where a deletion attempt currently stands (F014-T2).
sealed class DeletionState {
  const DeletionState();
}

class DeletionIdle extends DeletionState {
  const DeletionIdle();
}

/// A step is running. [step] drives the progress copy.
class DeletionRunning extends DeletionState {
  const DeletionRunning(this.step);
  final DeletionStep step;
}

/// Firebase wants proof the session is still live before it will delete the
/// Auth record. **Every Firestore step has already completed** by the time this
/// appears — re-authenticating and retrying resumes at the final step, and the
/// earlier ones no-op (F014-AC3/AC5).
class DeletionNeedsReauth extends DeletionState {
  const DeletionNeedsReauth();
}

class DeletionFailed extends DeletionState {
  const DeletionFailed(this.message);
  final String message;
}

class DeletionDone extends DeletionState {
  const DeletionDone();
}

/// Drives account deletion for the UI. Deliberately not an `AsyncNotifier`:
/// this is a multi-step process whose *progress* is part of the design, and
/// `AsyncValue`'s three states cannot express "needs re-auth, having already
/// deleted the data".
class AccountDeletionController extends Notifier<DeletionState> {
  @override
  DeletionState build() => const DeletionIdle();

  /// Runs the sequence. Call again after [DeletionNeedsReauth] is cleared by
  /// [reauthenticate]; the completed steps repeat harmlessly.
  Future<void> deleteAccount() async {
    final user = ref.read(authControllerProvider).value;
    if (user == null) {
      state = const DeletionFailed('You are not signed in.');
      return;
    }
    try {
      await ref.read(accountDeletionRepositoryProvider).deleteAccount(
            uid: user.uid,
            onProgress: (step) => state = DeletionRunning(step),
          );
      state = const DeletionDone();
      // Drop the auth state so the router's redirect returns to sign-in.
      await ref.read(authControllerProvider.notifier).signOut();
    } on AuthFailure catch (e) {
      state = switch (e.kind) {
        AuthFailureKind.requiresRecentLogin => const DeletionNeedsReauth(),
        AuthFailureKind.network => const DeletionFailed(
            "Couldn't reach the server. Your account has not been deleted — "
            'check your connection and try again.',
          ),
        _ => const DeletionFailed(
            "Something went wrong and your account was not fully deleted. "
            'Please try again.',
          ),
      };
    } catch (_) {
      // A Firestore/Storage failure mid-sequence. Saying "not fully deleted" is
      // the honest phrasing: some steps may have succeeded, and retrying is
      // both safe and the right move.
      state = const DeletionFailed(
        "Something went wrong and your account was not fully deleted. "
        'Please try again — it will pick up where it stopped.',
      );
    }
  }

  /// Proves identity, then resumes. [password] is needed only for accounts that
  /// sign in with one; Google re-prompts natively.
  Future<void> reauthenticate({String? password}) async {
    try {
      await ref.read(authRepositoryProvider).reauthenticate(password: password);
    } on AuthFailure {
      state = const DeletionFailed(
        "That didn't match. Your account has not been deleted.",
      );
      return;
    }
    await deleteAccount();
  }

  void reset() => state = const DeletionIdle();
}

final accountDeletionControllerProvider =
    NotifierProvider<AccountDeletionController, DeletionState>(
  AccountDeletionController.new,
);
