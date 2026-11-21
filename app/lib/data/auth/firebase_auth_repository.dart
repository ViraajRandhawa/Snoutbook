import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'app_user.dart';
import 'auth_repository.dart';

/// Real [AuthRepository] backed by `firebase_auth` (F-002): email/password,
/// Google, Apple, and the beta's anonymous guest path. Maps the Firebase `User` to the
/// app's domain [AppUser] so no `firebase_*` type leaks past the data layer.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository(this._auth);

  final FirebaseAuth _auth;

  AppUser? _map(User? user) => user == null
      ? null
      // Anonymous sign-in carries no displayName, so we derive a stable
      // pseudonym (comments need a name to attribute posts to). A real
      // displayName from account creation or Google wins when present.
      : AppUser(
          uid: user.uid,
          displayName: (user.displayName?.trim().isNotEmpty ?? false)
              ? user.displayName!.trim()
              : pseudonymFor(user.uid),
        );

  @override
  Future<AppUser?> currentUser() async {
    final user = _auth.currentUser;
    if (user != null) return _map(user);
    // On a cold start Firebase may not have restored a persisted session yet;
    // the first auth-state event tells us the settled truth (user or null).
    final restored = await _auth.authStateChanges().first;
    return _map(restored);
  }

  @override
  Future<String?> idToken({bool forceRefresh = false}) async {
    final user = _auth.currentUser ?? await _auth.authStateChanges().first;
    return user?.getIdToken(forceRefresh);
  }

  @override
  Future<AppUser> signInWithEmail(String email, String password) =>
      _run(() async {
        final credential = await _auth.signInWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
        return _map(credential.user)!;
      });

  @override
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) =>
      _run(() async {
        final credential = await _auth.createUserWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
        // The Auth profile carries the name so future sessions restore it
        // without a Firestore read; users/{uid} mirrors it for attribution
        // (UserRepository, F002-T2).
        final name = displayName.trim();
        if (name.isEmpty) return _map(credential.user)!;
        await credential.user!.updateDisplayName(name);
        return AppUser(uid: credential.user!.uid, displayName: name);
      });

  @override
  Future<AppUser> signInWithGoogle() => _run(() async {
        final provider = GoogleAuthProvider();
        // Web gets the popup; iOS/Android get the SDK-brokered native flow.
        // Both stay inside firebase_auth — no extra sign-in package to
        // configure per platform (dependencies.md rule 1).
        final credential = kIsWeb
            ? await _auth.signInWithPopup(provider)
            : await _auth.signInWithProvider(provider);
        return _map(credential.user)!;
      });

  @override
  Future<AppUser> signInWithApple() => _run(() async {
        // Native Apple sheet on iOS, through firebase_auth like Google. Apple
        // sends the user's name only on the first authorization; the plugin
        // hands it to Firebase with the credential, but the User that comes
        // back may not carry it yet. So a new account reloads once, and keeps
        // the Apple name on its Auth profile, which is where every later
        // session (and users/{uid}, via ensureProfile) reads it from. With no
        // name given (the person hid it), the pseudonym stays, changeable on
        // the You page. Asking for a name again would go against guideline 4.8.
        final credential = await _auth.signInWithProvider(_appleProvider());
        final user = credential.user!;
        if (credential.additionalUserInfo?.isNewUser == true &&
            (user.displayName ?? '').trim().isEmpty) {
          await user.reload();
          final fresh = _auth.currentUser ?? user;
          final fromApple = _appleName(fresh);
          if (fromApple != null) {
            if ((fresh.displayName ?? '').trim().isEmpty) {
              await fresh.updateDisplayName(fromApple);
            }
            return AppUser(uid: fresh.uid, displayName: fromApple);
          }
          return _map(fresh)!;
        }
        return _map(user)!;
      });

  @override
  Future<AppUser> signInAsGuest() => _run(() async {
        final credential = await _auth.signInAnonymously();
        return _map(credential.user)!;
      });

  @override
  Future<void> sendPasswordReset(String email) =>
      _run(() => _auth.sendPasswordResetEmail(email: email.trim()));

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Future<void> updateDisplayName(String displayName) =>
      _run(() async => _auth.currentUser?.updateDisplayName(displayName.trim()));

  @override
  Future<void> deleteAccount() => _run(() async {
        final user = _auth.currentUser;
        // Already gone (a retry after a partial run) is success, not an error —
        // the sequence must converge when re-run (F014-AC3).
        if (user == null) return;
        // Guideline 5.1.1(v): deleting an account that used Sign in with Apple
        // must also revoke its Apple tokens. Revoking needs a fresh
        // authorization code, so Apple users confirm once more here. That
        // re-authentication also satisfies Firebase's recent-login check.
        if (!kIsWeb && _hasProvider(user, 'apple.com')) {
          final fresh = await user.reauthenticateWithProvider(_appleProvider());
          final code = fresh.additionalUserInfo?.authorizationCode;
          if (code != null) {
            try {
              await _auth.revokeTokenWithAuthorizationCode(code);
            } on FirebaseAuthException {
              // Revocation is best effort: it needs the Sign in with Apple key
              // configured in Firebase. The account is deleted either way.
            }
          }
        }
        await user.delete();
      });

  @override
  Future<void> reauthenticate({String? password}) => _run(() async {
        final user = _auth.currentUser;
        if (user == null) throw const AuthFailure(AuthFailureKind.invalidCredentials);
        // Which proof depends on how they signed in. Password accounts can be
        // re-checked silently; federated ones must go back through the provider,
        // which re-prompts natively.
        final isPassword = user.providerData.any((p) => p.providerId == 'password');
        if (isPassword) {
          final email = user.email;
          if (email == null || password == null) {
            throw const AuthFailure(AuthFailureKind.invalidCredentials);
          }
          await user.reauthenticateWithCredential(
            EmailAuthProvider.credential(email: email, password: password),
          );
          return;
        }
        final AuthProvider provider = _hasProvider(user, 'apple.com')
            ? _appleProvider()
            : GoogleAuthProvider();
        if (kIsWeb) {
          await user.reauthenticateWithPopup(provider);
        } else {
          await user.reauthenticateWithProvider(provider);
        }
      });

  static bool _hasProvider(User user, String providerId) =>
      user.providerData.any((p) => p.providerId == providerId);

  /// The name Apple gave at sign-up: the account's own, else the apple.com
  /// provider entry's. Null when the person shared no name.
  static String? _appleName(User user) {
    final names = [
      user.displayName,
      for (final p in user.providerData)
        if (p.providerId == 'apple.com') p.displayName,
    ];
    for (final n in names) {
      final t = n?.trim() ?? '';
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  static AppleAuthProvider _appleProvider() => AppleAuthProvider()
    ..addScope('email')
    ..addScope('name');

  /// Translates at the boundary so no `firebase_*` type escapes the data
  /// layer, and so the UI can say something true about *why* (frontend.md).
  Future<T> _run<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_kindFor(e));
    }
  }
}

/// Maps a [FirebaseAuthException] onto the app's own failure vocabulary.
///
/// The codes that mean "sign-in isn't switched on" are verified against the
/// real backend, not guessed:
///  - `configuration-not-found` / `CONFIGURATION_NOT_FOUND` — Identity Platform
///    has never been initialized on the project (observed on `pawid-app-dev`
///    pre-TD-BETA-AUTH: `accounts:signUp` → 400 CONFIGURATION_NOT_FOUND).
///  - `operation-not-allowed` / `admin-restricted-operation` — Identity Platform
///    *is* initialized but the attempted provider is off.
///
/// All are the same instruction to the reader: go turn it on. Matching on
/// the message too, because FlutterFire sometimes surfaces the raw backend
/// string as `internal-error` rather than a typed code.
AuthFailureKind _kindFor(FirebaseAuthException e) {
  final raw = '${e.code} ${e.message ?? ''}'.toUpperCase();
  bool has(String needle) =>
      raw.contains(needle) || raw.contains(needle.replaceAll('-', '_'));

  if (has('CONFIGURATION-NOT-FOUND') ||
      has('OPERATION-NOT-ALLOWED') ||
      has('ADMIN-RESTRICTED-OPERATION')) {
    return AuthFailureKind.signInDisabled;
  }
  // Firebase folds wrong-password/user-not-found into invalid-credential
  // (email enumeration protection); the older codes still appear on projects
  // with enumeration protection off, so match all of them.
  if (has('INVALID-CREDENTIAL') ||
      has('INVALID-LOGIN-CREDENTIALS') ||
      has('WRONG-PASSWORD') ||
      has('USER-NOT-FOUND')) {
    return AuthFailureKind.invalidCredentials;
  }
  if (has('EMAIL-ALREADY-IN-USE')) return AuthFailureKind.emailInUse;
  if (has('WEAK-PASSWORD')) return AuthFailureKind.weakPassword;
  if (has('INVALID-EMAIL')) return AuthFailureKind.invalidEmail;
  if (has('POPUP-CLOSED-BY-USER') ||
      has('CANCELLED-POPUP-REQUEST') ||
      has('USER-CANCELLED') ||
      has('WEB-CONTEXT-CANCELED') ||
      // Closing the native Apple sheet: ASAuthorizationError.canceled (1001).
      has('CANCELED') ||
      raw.contains('ERROR 1001')) {
    return AuthFailureKind.cancelled;
  }
  if (has('NETWORK-REQUEST-FAILED')) return AuthFailureKind.network;
  // Firebase refuses `user.delete()` on a stale session. This is a prompt, not
  // a failure — the deletion flow re-authenticates and retries (F014-AC5).
  if (has('REQUIRES-RECENT-LOGIN')) return AuthFailureKind.requiresRecentLogin;
  return AuthFailureKind.unknown;
}
