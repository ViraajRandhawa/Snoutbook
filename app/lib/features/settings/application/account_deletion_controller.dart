import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthRetryableFetchException;

import '../../../data/account/account_deletion_repository.dart';
import '../../../data/auth/auth_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../notifications/application/push_service.dart';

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
    // The state lives while a deletion runs, even off the screen; after that
    // it goes with the screen, so the next visit starts fresh (M28).
    final alive = ref.keepAlive();
    try {
      await _delete();
    } finally {
      alive.close();
    }
  }

  /// No answer from the server. The deletion is one step there, so it either
  /// happened or it didn't, and trying again is safe both ways.
  static const _noAnswer = DeletionFailed(
      'Sorry, we couldn’t connect. Check your connection and try again.');

  /// How long the sign-out waits for push to be taken off the phone.
  static const _pushLimit = Duration(seconds: 5);

  Future<void> _delete() async {
    final user = ref.read(authControllerProvider).value;
    if (user == null) {
      state = const DeletionFailed('You’re not signed in.');
      return;
    }
    final auth = ref.read(authControllerProvider.notifier)..endingSession = true;
    try {
      await ref.read(accountDeletionRepositoryProvider).deleteAccount(
            uid: user.uid,
            onProgress: (step) => state = DeletionRunning(step),
          );
      state = const DeletionDone();
      // `pushTokens/{uid}` went with the data; the phone's topics and token
      // go now.
      try {
        await ref.read(pushServiceProvider).forget().timeout(_pushLimit);
      } on Object {
        // Push is best effort, and a slow network must not keep a deleted
        // account on screen: the sign-out below hands over what is left.
      }
      // Drop the auth state so the router's redirect returns to sign-in.
      await ref.read(authControllerProvider.notifier).signOut();
    } on AuthFailure catch (e) {
      state = switch (e.kind) {
        AuthFailureKind.requiresRecentLogin => const DeletionNeedsReauth(),
        // Backed out of Apple's confirmation, before anything was deleted.
        AuthFailureKind.cancelled => const DeletionFailed(
            'You closed Apple’s confirmation. Your account hasn’t been deleted.',
          ),
        AuthFailureKind.network => const DeletionFailed(
            'Sorry, we couldn’t connect. Your account hasn’t been deleted. Check your '
            'connection and try again.',
          ),
        _ => const DeletionFailed(
            'Sorry, something went wrong. Your account isn’t fully deleted yet. Try '
            'again.',
          ),
      };
    } on ClientException {
      state = _noAnswer;
    } on TimeoutException {
      state = _noAnswer;
    } on AuthRetryableFetchException {
      // The session had to be renewed first, and that didn't get through.
      state = _noAnswer;
    } catch (_) {
      // A Firestore/Storage failure mid-sequence. Saying "not fully deleted" is
      // the honest phrasing: some steps may have succeeded, and retrying is
      // both safe and the right move.
      state = const DeletionFailed(
        'Sorry, something went wrong. Your account isn’t fully deleted yet. Try '
        'again and it will continue where it stopped.',
      );
    } finally {
      auth.endingSession = false;
    }
  }

  /// Proves identity, then resumes. [password] is needed only for accounts that
  /// sign in with one; Google re-prompts natively.
  Future<void> reauthenticate({String? password}) async {
    final alive = ref.keepAlive();
    try {
      await _reauthenticate(password);
    } finally {
      alive.close();
    }
  }

  Future<void> _reauthenticate(String? password) async {
    try {
      await ref.read(authRepositoryProvider).reauthenticate(password: password);
    } on AuthFailure {
      state = const DeletionFailed(
        'That didn’t match. Your account hasn’t been deleted.',
      );
      return;
    }
    await _delete();
  }

  void reset() => state = const DeletionIdle();
}

final accountDeletionControllerProvider =
    NotifierProvider.autoDispose<AccountDeletionController, DeletionState>(
  AccountDeletionController.new,
);
