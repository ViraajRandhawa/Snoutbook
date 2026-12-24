import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_user.dart';

/// Why an auth operation failed, in the app's own vocabulary — never a
/// `FirebaseAuthException` (data layer returns domain types, per frontend.md;
/// mapping table in errors-and-logging.md).
enum AuthFailureKind {
  /// The attempted sign-in provider is not enabled on the Firebase project
  /// (a console action). Must be *shown*, not swallowed into a spinner.
  signInDisabled,

  /// Email/password didn't match an account. Firebase deliberately no longer
  /// distinguishes wrong-password from no-such-user (enumeration protection),
  /// so neither do we.
  invalidCredentials,

  /// Account creation with an email that already has an account.
  emailInUse,

  /// The password doesn't meet policy (Firebase default + our 8-char minimum,
  /// security.md § authentication).
  weakPassword,

  /// Malformed email address.
  invalidEmail,

  /// The person backed out (closed the Google popup, cancelled the flow).
  /// Not an error to show — the UI returns to idle.
  cancelled,

  /// Offline or the request couldn't reach Firebase.
  network,

  /// Firebase refuses a sensitive operation (account deletion) because the
  /// session is old. Not a failure to show as an error — the UI must ask the
  /// person to prove it is still them, then retry (F014-AC5).
  requiresRecentLogin,

  /// The Supabase cutover build only (ADR-0049 § 8): this phone's old account
  /// signed in another way ([AuthFailure.providers]); signing in like that
  /// brings its dogs back, this way would start an empty account.
  useEarlierSignIn,

  /// An email account whose address is not confirmed yet: the link is in
  /// [AuthFailure.email]'s inbox. Not an error to show in red.
  confirmEmail,

  /// Asked again too soon: Supabase sends one mail a minute per address.
  tooSoon,

  unknown,
}

class AuthFailure implements Exception {
  const AuthFailure(this.kind, {this.providers = const [], this.email});

  final AuthFailureKind kind;

  /// For [AuthFailureKind.useEarlierSignIn]: Firebase provider ids.
  final List<String> providers;

  /// For [AuthFailureKind.confirmEmail]: where the link went.
  final String? email;

  @override
  String toString() => 'AuthFailure($kind)';
}

/// The app's view of authentication (F-002). The real implementation wraps
/// `firebase_auth`; the app and its tests depend only on this interface, so the
/// whole app is exercisable without Firebase (ADR-0016).
abstract class AuthRepository {
  /// The current user, or `null` when signed out.
  Future<AppUser?> currentUser();

  /// A Firebase ID token for the signed-in user, or `null` when signed out.
  /// The only place a raw auth token crosses this abstraction — needed by the
  /// AI client (F-011) to authenticate `/v1/analyze` calls. [forceRefresh]
  /// bypasses the cached token — used to recover from a stale-token 401.
  /// Throws `AuthFailure(network)` when an expired token could not be renewed
  /// for lack of network: offline is not signed out (H9).
  Future<String?> idToken({bool forceRefresh = false});

  /// Email + password sign-in (S-02).
  Future<AppUser> signInWithEmail(String email, String password);

  /// Account creation with a display name (S-03). The display name is set on
  /// the Auth profile; the `users/{uid}` doc is the caller's job
  /// (UserRepository) so this layer stays Firestore-free.
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  });

  /// Google sign-in (S-02, the first-placed button).
  Future<AppUser> signInWithGoogle();

  /// Sign in with Apple (S-02). iOS only. App Review guideline 4.8 requires it
  /// next to Google sign-in.
  Future<AppUser> signInWithApple();

  /// Sends the confirmation link again (after
  /// [AuthFailureKind.confirmEmail]).
  Future<void> resendConfirmation(String email);

  /// Fires Firebase's standard password-reset email. Completes normally even
  /// for unknown addresses where the backend says so (no account enumeration).
  Future<void> sendPasswordReset(String email);

  /// Signs out.
  Future<void> signOut();

  /// Updates the Auth profile's display name (S-11). The `users/{uid}` mirror
  /// is `UserRepository`'s job, so this layer stays Firestore-free.
  Future<void> updateDisplayName(String displayName);

  /// Deletes the Firebase Auth record — **the irreversible last step** of
  /// account deletion, run only after every Firestore/Storage step succeeded.
  ///
  /// Throws `AuthFailure(requiresRecentLogin)` when the session is too old;
  /// the caller re-authenticates and calls again.
  Future<void> deleteAccount();

  /// Proves the person is still themselves, for a sensitive operation.
  /// [password] is required for password accounts and ignored by providers
  /// that re-prompt natively (Google).
  Future<void> reauthenticate({String? password});
}

/// A repository that can ask the server who is signed in. `currentUser` is
/// what this phone remembers, which another phone may have changed since.
abstract interface class ServerUser {
  /// Throws when the server didn't answer.
  Future<AppUser> serverUser();
}

/// In-memory fake used by widget tests (and only tests — `main()` wires the
/// real `FirebaseAuthRepository`).
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({AppUser? initialUser}) : _user = initialUser;

  AppUser? _user;

  /// Accounts known to [signInWithEmail]: email → (password, displayName).
  final Map<String, (String, String)> accounts = {};

  /// Emails [sendPasswordReset] was called with, for assertions.
  final List<String> resetEmails = [];

  @override
  Future<AppUser?> currentUser() async => _user;

  @override
  Future<String?> idToken({bool forceRefresh = false}) async =>
      _user == null ? null : 'fake-id-token';

  /// When true, new accounts must confirm their email before signing in, as
  /// on Supabase with confirmation on.
  bool confirmEmails = false;

  /// Accounts waiting for that confirmation.
  final Set<String> unconfirmed = {};

  /// Emails [resendConfirmation] was called with, for assertions.
  final List<String> resentEmails = [];

  @override
  Future<void> resendConfirmation(String email) async {
    resentEmails.add(email);
  }

  @override
  Future<AppUser> signInWithEmail(String email, String password) async {
    final account = accounts[email];
    if (account == null || account.$1 != password) {
      throw const AuthFailure(AuthFailureKind.invalidCredentials);
    }
    if (unconfirmed.contains(email)) {
      throw AuthFailure(AuthFailureKind.confirmEmail, email: email);
    }
    return _user = AppUser(uid: 'uid-$email', displayName: account.$2);
  }

  @override
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) async {
    if (accounts.containsKey(email)) {
      throw const AuthFailure(AuthFailureKind.emailInUse);
    }
    accounts[email] = (password, displayName);
    if (confirmEmails) {
      unconfirmed.add(email);
      throw AuthFailure(AuthFailureKind.confirmEmail, email: email);
    }
    return _user = AppUser(uid: 'uid-$email', displayName: displayName);
  }

  @override
  Future<AppUser> signInWithGoogle() async {
    return _user = const AppUser(uid: 'google-uid', displayName: 'Google User');
  }

  @override
  Future<AppUser> signInWithApple() async {
    return _user = const AppUser(uid: 'apple-uid', displayName: 'Apple User');
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    resetEmails.add(email);
  }

  @override
  Future<void> signOut() async {
    _user = null;
  }

  /// When true, the next [deleteAccount] throws `requiresRecentLogin` and then
  /// clears the flag — so a test can drive the re-auth path and its retry.
  bool requiresRecentLoginOnce = false;

  /// Set by [deleteAccount]; lets tests assert Auth deletion happened *last*.
  bool accountDeleted = false;

  @override
  Future<void> updateDisplayName(String displayName) async {
    final user = _user;
    if (user != null) _user = AppUser(uid: user.uid, displayName: displayName);
  }

  @override
  Future<void> deleteAccount() async {
    if (requiresRecentLoginOnce) {
      requiresRecentLoginOnce = false;
      throw const AuthFailure(AuthFailureKind.requiresRecentLogin);
    }
    accountDeleted = true;
    _user = null;
  }

  @override
  Future<void> reauthenticate({String? password}) async {}
}

/// Must be overridden in a `ProviderScope`: the real `FirebaseAuthRepository`
/// in `main()`, fakes in tests.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  throw UnimplementedError(
    'authRepositoryProvider must be overridden (FakeAuthRepository in tests; '
    'FirebaseAuthRepository in main()).',
  );
});
