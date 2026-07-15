import 'package:firebase_auth/firebase_auth.dart';

import 'app_user.dart';
import 'auth_repository.dart';

/// Real [AuthRepository] backed by `firebase_auth`. The beta uses anonymous
/// sign-in: a stranger can give a dog an identity without creating an account
/// (F-002's Google/email flows arrive later). Maps the Firebase `User` to the
/// app's domain [AppUser] so no `firebase_*` type leaks past the data layer.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository(this._auth);

  final FirebaseAuth _auth;

  AppUser? _map(User? user) => user == null
      ? null
      // Anonymous sign-in carries no displayName, so we derive a stable
      // pseudonym (F-015: chat needs a name to attribute messages to). A real
      // displayName from F-002's Google/email flows wins when present.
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
  Future<AppUser> signIn() async {
    try {
      final credential = await _auth.signInAnonymously();
      return _map(credential.user)!;
    } on FirebaseAuthException catch (e) {
      // Translate at the boundary so no firebase_* type escapes the data layer,
      // and so the UI can say something true about *why* (frontend.md).
      throw AuthFailure(_kindFor(e));
    }
  }

  @override
  Future<void> signOut() => _auth.signOut();
}

/// Maps a [FirebaseAuthException] onto the app's own failure vocabulary.
///
/// The codes that mean "sign-in isn't switched on" are verified against the
/// real backend, not guessed:
///  - `configuration-not-found` / `CONFIGURATION_NOT_FOUND` — Identity Platform
///    has never been initialized on the project. This is what `pawid-app-dev`
///    actually returns today (observed: `accounts:signUp` → 400
///    CONFIGURATION_NOT_FOUND), and it's precisely the console-gated state
///    TD-BETA-AUTH describes.
///  - `operation-not-allowed` / `admin-restricted-operation` — Identity Platform
///    *is* initialized but the Anonymous provider is off.
///
/// All four are the same instruction to the reader: go turn it on. Matching on
/// the message too, because FlutterFire sometimes surfaces the raw backend
/// string as `internal-error` rather than a typed code.
AuthFailureKind _kindFor(FirebaseAuthException e) {
  final raw = '${e.code} ${e.message ?? ''}'.toUpperCase();
  if (raw.contains('CONFIGURATION_NOT_FOUND') ||
      raw.contains('CONFIGURATION-NOT-FOUND') ||
      raw.contains('OPERATION-NOT-ALLOWED') ||
      raw.contains('OPERATION_NOT_ALLOWED') ||
      raw.contains('ADMIN-RESTRICTED-OPERATION') ||
      raw.contains('ADMIN_RESTRICTED_OPERATION')) {
    return AuthFailureKind.signInDisabled;
  }
  if (raw.contains('NETWORK-REQUEST-FAILED') ||
      raw.contains('NETWORK_REQUEST_FAILED')) {
    return AuthFailureKind.network;
  }
  return AuthFailureKind.unknown;
}
