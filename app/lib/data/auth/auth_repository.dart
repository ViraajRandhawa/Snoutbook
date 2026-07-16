import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_user.dart';

/// Why sign-in failed, in the app's own vocabulary — never a
/// `FirebaseAuthException` (data layer returns domain types, per frontend.md).
enum AuthFailureKind {
  /// No sign-in provider is enabled on the Firebase project. This is the
  /// expected state until TD-BETA-AUTH is repaid (a human console click), and
  /// it must be *shown*, not swallowed into a spinner.
  signInDisabled,

  /// Offline or the request couldn't reach Firebase.
  network,

  unknown,
}

class AuthFailure implements Exception {
  const AuthFailure(this.kind);

  final AuthFailureKind kind;

  @override
  String toString() => 'AuthFailure($kind)';
}

/// The app's view of authentication. The real implementation wraps
/// `firebase_auth` (F001-T2); the app and its tests depend only on this
/// interface, so the whole app is exercisable without Firebase (ADR-0016).
abstract class AuthRepository {
  /// The current user, or `null` when signed out.
  Future<AppUser?> currentUser();

  /// Signs in. Skeleton stand-in for F-002's real Google/email flows.
  Future<AppUser> signIn();

  /// Signs out.
  Future<void> signOut();
}

/// In-memory fake used by the M0 skeleton and by widget tests. Replaced by a
/// `FirebaseAuthRepository` in F001-T2 — after which it survives only in tests.
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({AppUser? initialUser}) : _user = initialUser;

  AppUser? _user;

  @override
  Future<AppUser?> currentUser() async => _user;

  @override
  Future<AppUser> signIn() async {
    const uid = 'fake-uid';
    final user = AppUser(uid: uid, displayName: pseudonymFor(uid));
    _user = user;
    return user;
  }

  @override
  Future<void> signOut() async {
    _user = null;
  }
}

/// Must be overridden in a `ProviderScope`: the fake in `main()` and tests for
/// the M0 skeleton, the real `FirebaseAuthRepository` from F001-T2.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  throw UnimplementedError(
    'authRepositoryProvider must be overridden (FakeAuthRepository in the '
    'skeleton; FirebaseAuthRepository from F001-T2).',
  );
});
