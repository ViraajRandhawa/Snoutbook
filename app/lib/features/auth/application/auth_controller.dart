import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/auth/app_user.dart';
import '../../../data/auth/auth_repository.dart';
import '../../../data/users/user_repository.dart';
import '../../notifications/application/push_service.dart';
import '../../../data/dogs/dog_repository.dart';
import '../../../data/supabase/legacy_claim.dart';
import '../../../core/errors/crash_reporter.dart';
import 'email_otp_signup.dart';

/// Owns authentication state for the UI as an [AsyncValue], so loading/error
/// states cannot be forgotten (ADR-0016 / Screens). All of F-002's entry
/// points (email, Google, Apple, create-account) funnel through here, and every
/// signed-in outcome ensures the `users/{uid}` profile doc exists (F002-T2).
class AuthController extends AsyncNotifier<AppUser?> {
  /// Counts sign-in attempts, so a cancelled one that finishes late can be
  /// told from the current one.
  int _attempt = 0;

  /// A signed-in user whose initial [UserRepository.ensureProfile] failed
  /// (for example, a dropped connection at sign-in). Retried on resume and by
  /// a bounded timer so nobody is left without a profile row.
  AppUser? _unensured;
  bool _ensuring = false;
  int _ensureTries = 0;
  Timer? _ensureRetry;
  static const _ensureDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
  ];

  @override
  Future<AppUser?> build() async {
    final ended = ref
        .read(sessionEndedProvider)
        .listen((_) => _sessionEnded(), onError: (Object _) {});
    ref.onDispose(() {
      ended.cancel();
      _ensureRetry?.cancel();
    });
    final user = await ref.read(authRepositoryProvider).currentUser();
    // Not awaited: the first screen doesn't wait a round trip for it.
    unawaited(_ensureProfile(user));
    return user;
  }

  /// The session ended without [signOut]: the server refused to renew it, or
  /// the account was deleted on another phone. Show that, as a sign-out, so
  /// the router takes the person to sign-in instead of leaving every screen
  /// to fail on its own (H8).
  Future<void> _sessionEnded() async {
    if (endingSession || state.value == null) return;
    // An old event (a stream that replays its last one): the phone has a
    // session again, so nothing ended.
    if (await ref.read(authRepositoryProvider).currentUser() != null) return;
    // As a sign-out, so push forgets the account on this phone too.
    if (ref.mounted && state.value != null) await signOut();
  }

  /// True while this phone ends its own session (account deletion), whose
  /// `signedOut` event is not news: the flow shows its own end.
  bool endingSession = false;

  Future<void> signInWithEmail(String email, String password) =>
      _signIn(
          SignInMethod.email,
          () => ref
              .read(authRepositoryProvider)
              .signInWithEmail(email, password));

  Future<void> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) =>
      _signIn(
          SignInMethod.create,
          () => ref.read(authRepositoryProvider).createAccount(
                displayName: displayName,
                email: email,
                password: password,
              ));

  Future<void> signInWithGoogle() =>
      _signIn(SignInMethod.google,
          () => ref.read(authRepositoryProvider).signInWithGoogle());

  Future<void> signInWithApple() =>
      _signIn(SignInMethod.apple,
          () => ref.read(authRepositoryProvider).signInWithApple());

  /// Fire-and-confirm; the screen shows its own "sent" affordance. Kept off
  /// [state] so a reset request doesn't knock a visible auth error off screen.
  Future<void> sendPasswordReset(String email) =>
      ref.read(authRepositoryProvider).sendPasswordReset(email);

  /// Off [state] too, so the "check your email" card stays on screen.
  Future<void> resendConfirmation(String email) =>
      ref.read(authRepositoryProvider).resendConfirmation(email);

  /// Forgets a failed attempt, once the place that showed it has gone.
  void clearError() {
    if (state.hasError) state = const AsyncData<AppUser?>(null);
  }

  /// Stops waiting for a sign-in (a Google page left open never answers).
  void cancelSignIn() {
    _attempt++;
    ref.read(signInPendingProvider.notifier).set(null);
  }

  /// The sign-in screen comes up at once; what needs the network happens
  /// behind it, with the old account's own credentials, so it cannot touch
  /// whoever signs in next.
  Future<void> signOut() async {
    cancelSignIn();
    _unensured = null;
    _ensureTries = 0;
    _ensureRetry?.cancel();
    _ensureRetry = null;
    Future<void> Function() serverPart = () async {};
    final uid = state.value?.uid;
    if (uid != null) {
      try {
        serverPart = await ref.read(pushServiceProvider).signOut(uid);
      } on Object {
        // Push is best effort.
      }
    }
    // The session goes from the phone first; only the server's copy is waited
    // for, and nobody waits to see that.
    final repo = ref.read(authRepositoryProvider);
    final leaving = repo.signOut();
    state = const AsyncData<AppUser?>(null);
    // Left "Set a password" this way: the next sign-in isn't sent back to it.
    final hadToSetPassword = ref.read(pendingPasswordProvider);
    if (hadToSetPassword) {
      unawaited(ref.read(pendingPasswordProvider.notifier).set(false));
    }
    ref.invalidate(dogsProvider);
    unawaited(serverPart());
    try {
      await leaving;
    } on Object catch (e) {
      reportFailure('sign out', e);
      // Still signed in on the phone: say so, rather than pretend.
      final still = await repo.currentUser();
      if (still != null) {
        // Not for whoever signed in meanwhile.
        if (hadToSetPassword && still.uid == uid) {
          ref.read(pendingPasswordProvider.notifier).set(true).ignore();
        }
        state = AsyncData<AppUser?>(still);
      }
    }
  }

  Future<void> _signIn(
      SignInMethod method, Future<AppUser> Function() attempt) async {
    if (ref.read(signInPendingProvider) != null) return;
    final pending = ref.read(signInPendingProvider.notifier)..set(method);
    final ticket = ++_attempt;
    // [state] is left alone until there is an answer: the screen stays, with
    // the spinner on the button that was tapped.
    try {
      final user = await attempt();
      if (ticket != _attempt) return await _reconcile();
      unawaited(_ensureProfile(user));
      // Signed in another way: an unopened email link must not send them to
      // set a password (T11). Cleared before the router sees the user.
      if (ref.read(pendingPasswordProvider)) {
        unawaited(ref.read(pendingPasswordProvider.notifier).set(false));
      }
      state = AsyncData<AppUser?>(user);
    } on AuthFailure catch (e, stack) {
      if (ticket != _attempt) return await _reconcile();
      // Backing out of a flow (closing the Apple sheet) is not an error to
      // display — stay as we were.
      if (e.kind != AuthFailureKind.cancelled) {
        state = AsyncError<AppUser?>(e, stack);
      }
    } catch (e, stack) {
      if (ticket != _attempt) return await _reconcile();
      state = AsyncError<AppUser?>(e, stack);
    } finally {
      if (ticket == _attempt) pending.set(null);
    }
  }

  /// A cancelled sign-in finished after all: show whoever the phone is really
  /// signed in as, so the screen and the session never disagree.
  Future<void> _reconcile() async {
    final user = await ref.read(authRepositoryProvider).currentUser();
    if (user?.uid == state.value?.uid) return;
    unawaited(_ensureProfile(user));
    state = AsyncData<AppUser?>(user);
  }

  /// Retries a previously failed [_ensureProfile] (called on app resume and
  /// by the bounded backoff timer).
  Future<void> retryEnsureProfile() async {
    final user = _unensured;
    if (user == null || _ensuring) return;
    if (state.value?.uid != user.uid) {
      _unensured = null;
      return;
    }
    await _ensureProfile(user, isRetry: true);
  }

  /// Best-effort: a missing/failed profile write must never block sign-in —
  /// failed attempts are retried on resume and by a bounded backoff timer so
  /// nobody is left without a profile row.
  Future<void> _ensureProfile(AppUser? user, {bool isRetry = false}) async {
    if (user == null) return;
    if (!isRetry) _ensureTries = 0;
    _ensureRetry?.cancel();
    _ensureRetry = null;
    _ensuring = true;
    try {
      // The old app's account may be moving in, which replaces this one's
      // rows (M30): never write alongside it. Still going after the wait:
      // leave it to the next start.
      // On a fresh sign-in the gate's run may start just after this check, so
      // the upsert can race it; harmless, since the claim then replaces the
      // row it made (sb15 N1 on #181).
      final claim = ref.read(legacyClaimProvider)?.running;
      if (claim != null) {
        try {
          await claim.timeout(const Duration(seconds: 60));
        } on Object {
          _unensured = user;
          return;
        }
        if (!ref.mounted) return;
      }
      await ref.read(userRepositoryProvider).ensureProfile(user);
      if (identical(_unensured, user) || _unensured?.uid == user.uid) {
        _unensured = null;
        _ensureTries = 0;
      }
    } catch (e) {
      _unensured = user;
      reportFailure('profile ensure failed', e); // no user id in logs (L3)
      if (ref.mounted && _ensureTries < _ensureDelays.length) {
        final delay = _ensureDelays[_ensureTries++];
        _ensureRetry = Timer(delay, () {
          if (ref.mounted) unawaited(retryEnsureProfile());
        });
      }
    } finally {
      _ensuring = false;
    }
  }
}

enum SignInMethod { email, create, google, apple }

/// The sign-in under way, or null.
class SignInPending extends Notifier<SignInMethod?> {
  @override
  SignInMethod? build() => null;

  void set(SignInMethod? method) => state = method;
}

final signInPendingProvider =
    NotifierProvider<SignInPending, SignInMethod?>(SignInPending.new);

/// Fires when the session ends without the app's own sign-out (H8). Supabase's
/// `signedOut` events in `main()`; never in tests unless one overrides it.
final sessionEndedProvider =
    Provider<Stream<void>>((ref) => const Stream<void>.empty());

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AppUser?>(AuthController.new);

/// The signed-in user, or null while signed out/loading. The one place features
/// ask "who am I" — so ownership checks (My Dogs, comment attribution) can't drift
/// apart by each reading auth state their own way.
final currentUserProvider = Provider<AppUser?>(
  (ref) => ref.watch(authControllerProvider).value,
);
