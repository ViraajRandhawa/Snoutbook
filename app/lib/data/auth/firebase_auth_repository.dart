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

  AppUser? _map(User? user) => user == null ? null : AppUser(uid: user.uid);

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
    final credential = await _auth.signInAnonymously();
    return _map(credential.user)!;
  }

  @override
  Future<void> signOut() => _auth.signOut();
}
