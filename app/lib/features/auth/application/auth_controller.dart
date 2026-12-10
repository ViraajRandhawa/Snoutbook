import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/auth/app_user.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../notifications/application/push_service.dart';

/// Owns authentication state for the UI as an [AsyncValue], so loading/error
/// states cannot be forgotten (ADR-0016 / Screens). All of F-002's entry
/// points (email, Google, Apple, create-account) funnel through here, and every
/// signed-in outcome ensures the `users/{uid}` profile doc exists (F002-T2).
class AuthController extends AsyncNotifier<AppUser?> {
  @override
  Future<AppUser?> build() async {
    final user = await ref.read(authRepositoryProvider).currentUser();
    await _ensureProfile(user);
    return user;
  }

  Future<void> signInWithEmail(String email, String password) =>
      _signIn(() =>
          ref.read(authRepositoryProvider).signInWithEmail(email, password));

  Future<void> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) =>
      _signIn(() => ref.read(authRepositoryProvider).createAccount(
            displayName: displayName,
            email: email,
            password: password,
          ));

  Future<void> signInWithGoogle() =>
      _signIn(() => ref.read(authRepositoryProvider).signInWithGoogle());

  Future<void> signInWithApple() =>
      _signIn(() => ref.read(authRepositoryProvider).signInWithApple());

  /// Fire-and-confirm; the screen shows its own "sent" affordance. Kept off
  /// [state] so a reset request doesn't knock a visible auth error off screen.
  Future<void> sendPasswordReset(String email) =>
      ref.read(authRepositoryProvider).sendPasswordReset(email);

  /// Off [state] too, so the "check your email" card stays on screen.
  Future<void> resendConfirmation(String email) =>
      ref.read(authRepositoryProvider).resendConfirmation(email);

  Future<void> signOut() async {
    // While still signed in: the token comes off `pushTokens/{uid}` and the
    // topics go. A failure here never blocks signing out.
    final uid = state.value?.uid;
    if (uid != null) {
      try {
        await ref.read(pushServiceProvider).signOut(uid);
      } on Object {
        // Push is best effort.
      }
    }
    state = const AsyncLoading<AppUser?>();
    state = await AsyncValue.guard<AppUser?>(() async {
      await ref.read(authRepositoryProvider).signOut();
      return null;
    });
  }

  Future<void> _signIn(Future<AppUser> Function() attempt) async {
    final previous = state;
    state = const AsyncLoading<AppUser?>();
    try {
      final user = await attempt();
      await _ensureProfile(user);
      state = AsyncData<AppUser?>(user);
    } on AuthFailure catch (e, stack) {
      // Backing out of a flow (closing the Google popup) is not an error to
      // display — return to where we were.
      if (e.kind == AuthFailureKind.cancelled) {
        state = previous.hasValue ? previous : const AsyncData<AppUser?>(null);
      } else {
        state = AsyncError<AppUser?>(e, stack);
      }
    } catch (e, stack) {
      state = AsyncError<AppUser?>(e, stack);
    }
  }

  /// Best-effort: a missing/failed profile write must never block sign-in —
  /// build() re-runs this every app start, so a transient failure self-heals.
  Future<void> _ensureProfile(AppUser? user) async {
    if (user == null) return;
    try {
      await ref.read(userRepositoryProvider).ensureProfile(user);
    } catch (e) {
      debugPrint('users/${user.uid} profile ensure failed: $e');
    }
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AppUser?>(AuthController.new);

/// The signed-in user, or null while signed out/loading. The one place features
/// ask "who am I" — so ownership checks (My Dogs, comment attribution) can't drift
/// apart by each reading auth state their own way.
final currentUserProvider = Provider<AppUser?>(
  (ref) => ref.watch(authControllerProvider).value,
);
