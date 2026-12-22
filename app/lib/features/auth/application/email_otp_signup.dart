import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/auth/auth_repository.dart';

/// Persisted while waiting for the person to open their email sign-up link and
/// set a password inside the app (T11).
const kPendingPasswordKey = 'pending_password_setup';

Future<bool> readPendingPassword() async =>
    (await SharedPreferences.getInstance()).getBool(kPendingPasswordKey) == true;

/// Supabase email OTP / magic-link sign-up + in-app password setup (T11).
/// Kept separate from [AuthRepository] so existing test fakes stay untouched.
abstract interface class EmailOtpAuth {
  Future<void> sendSignUpLink(String email);
  Future<void> setPassword(String password);
}

final emailOtpAuthProvider = Provider<EmailOtpAuth?>((ref) {
  // Object, so the `is` below can promote to the unrelated interface.
  final Object repo = ref.watch(authRepositoryProvider);
  return repo is EmailOtpAuth ? repo : null;
});

class PendingPassword extends Notifier<bool> {
  PendingPassword([this._initial = false]);
  final bool _initial;

  @override
  bool build() => _initial;

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    if (value) {
      await prefs.setBool(kPendingPasswordKey, true);
    } else {
      await prefs.remove(kPendingPasswordKey);
    }
  }
}

final pendingPasswordProvider =
    NotifierProvider<PendingPassword, bool>(PendingPassword.new);
