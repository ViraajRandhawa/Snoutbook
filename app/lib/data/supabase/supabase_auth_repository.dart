import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/errors/crash_reporter.dart';
import '../../core/format/text_limits.dart';
import '../auth/app_user.dart';
import '../auth/auth_repository.dart';
import '../../features/auth/application/email_otp_signup.dart';
import 'native_google.dart';

/// Supabase Auth behind the same [AuthRepository] the Firebase build uses
/// (ADR-0049). Apple and, on a phone, Google are native: an ID token with a
/// hashed nonce, handed to `signInWithIdToken` (sb31). Only the web build
/// still signs in to Google through the browser.
class SupabaseAuthRepository
    implements AuthRepository, EmailOtpAuth, ServerUser {
  SupabaseAuthRepository(
    this._client, {
    this.redirect = 'com.snoutbook.app://login-callback',
    this.afterSignIn,
    this.google,
  });

  /// The phone's own Google sheet; null on the web (the browser flow).
  final GoogleIdTokens? google;

  final sb.SupabaseClient _client;
  final String redirect;

  /// Runs after every sign-in, before it returns: the cutover build's claim
  /// of the old Firebase account (`LegacyClaim.afterSignIn`). May throw an
  /// [AuthFailure], which fails the sign-in.
  final Future<void> Function()? afterSignIn;

  Future<AppUser> _signedIn(AppUser user) async {
    await afterSignIn?.call();
    return user;
  }
  sb.GoTrueClient get _auth => _client.auth;

  static AppUser? map(sb.User? u) {
    if (u == null) return null;
    final meta = u.userMetadata ?? const {};
    final name = (meta['display_name'] ?? meta['full_name'] ?? meta['name']) as String?;
    // A Google or Apple name can be longer than the 40 the profile takes
    // (H10).
    return AppUser(
        uid: u.id, displayName: clampRunes((name ?? '').trim(), kMaxNameLength));
  }

  Future<T> _run<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on sb.AuthException catch (e, st) {
      final failure = authFailureFromSupabase(e);
      // The person only sees "something went wrong": the code is for us
      // (BUG-038). In the place's name, so two codes are two reports.
      if (failure.kind == AuthFailureKind.unknown) {
        reportFailure('auth: ${e.code ?? e.statusCode}', e, st);
      }
      throw failure;
    } on SignInWithAppleAuthorizationException catch (e, st) {
      if (e.code == AuthorizationErrorCode.canceled) {
        throw const AuthFailure(AuthFailureKind.cancelled);
      }
      reportFailure('auth: apple ${e.code.name}', e, st);
      throw const AuthFailure(AuthFailureKind.unknown);
    }
  }

  /// There are no guests any more (ADR-0050): a guest session left on the
  /// phone is dropped, and the person lands on sign-in.
  @override
  Future<AppUser?> currentUser() async {
    final u = _auth.currentUser;
    if (u == null || !u.isAnonymous) return map(u);
    try {
      await _auth.signOut(scope: sb.SignOutScope.local);
    } on sb.AuthException {
      // Signed out or not, it is not shown as signed in.
    }
    return null;
  }

  /// Reads only: renewing the session instead could end it (a 429 does).
  @override
  Future<AppUser> serverUser() => _run(() async {
        final user = map((await _auth.getUser()).user);
        if (user == null) throw const AuthFailure(AuthFailureKind.unknown);
        return user;
      });

  @override
  Future<String?> idToken({bool forceRefresh = false}) async {
    if (_auth.currentSession == null) return null;
    if (forceRefresh || _auth.currentSession!.isExpired) {
      try {
        await _auth.refreshSession();
      } on sb.AuthRetryableFetchException {
        // No network: still signed in, just offline (H9).
        throw const AuthFailure(AuthFailureKind.network);
      } on sb.AuthException {
        return null;
      }
    }
    return _auth.currentSession?.accessToken;
  }

  @override
  Future<AppUser> signInWithEmail(String email, String password) => _run(() async {
        try {
          final r = await _auth.signInWithPassword(email: email.trim(), password: password);
          return _signedIn(map(r.user)!);
        } on sb.AuthException catch (e) {
          if (e.code != 'email_not_confirmed') rethrow;
          throw AuthFailure(AuthFailureKind.confirmEmail, email: email.trim());
        }
      });

  @override
  Future<void> sendSignUpLink(String email) => _run(() => _auth.signInWithOtp(
        email: email.trim(),
        emailRedirectTo: kIsWeb ? null : redirect,
      ));

  @override
  Future<void> setPassword(String password) =>
      _run(() async {
        try {
          await _auth.updateUser(sb.UserAttributes(password: password));
        } on sb.AuthException catch (e) {
          // The account has this password already: nothing left to do.
          if (e.code != 'same_password') rethrow;
        }
      });

  @override
  Future<AppUser> createAccount({
    required String displayName,
    required String email,
    required String password,
  }) =>
      _run(() async {
        final name = clampRunes(displayName.trim(), kMaxNameLength);
        final r = await _auth.signUp(
          email: email.trim(),
          password: password,
          data: {if (name.isNotEmpty) 'display_name': name},
        );
        final u = r.user;
        if (u == null) throw unknownAuthFailure('sign-up gave no user');
        // Confirmation is on (ADR-0050): no session until the link is opened.
        // An address that already has an account gets this same answer and no
        // mail, so nobody can find out who has one.
        if (r.session == null) {
          throw AuthFailure(AuthFailureKind.confirmEmail, email: email.trim());
        }
        return _signedIn(AppUser(uid: u.id, displayName: name));
      });

  /// Google on a phone: the native sheet's ID token, its nonce checked by
  /// Supabase. An account with the same email (or a Google identity carried
  /// over from Firebase, same `sub`) is the same account: Supabase links it.
  @override
  Future<AppUser> signInWithGoogle() => _run(() async {
        final g = google;
        if (g == null) return _googleInBrowser();
        final (:token, :nonce) = await g.idToken();
        sb.AuthResponse r;
        try {
          r = await _auth.signInWithIdToken(
            provider: sb.OAuthProvider.google,
            idToken: token,
            nonce: nonce,
          );
        } on sb.AuthException catch (e) {
          // A platform whose Google SDK put no nonce in the token: the same
          // token without one (Supabase still refuses a token that has one).
          if (!e.message.toLowerCase().contains('nonce')) rethrow;
          r = await _auth.signInWithIdToken(
            provider: sb.OAuthProvider.google,
            idToken: token,
          );
        }
        final user = map(r.user);
        if (user == null) throw unknownAuthFailure('google gave no user');
        return _signedIn(user);
      });

  /// The web build's Google: Supabase's OAuth page in the browser.
  Future<AppUser> _googleInBrowser() async {
    final ok = await _auth.signInWithOAuth(
      sb.OAuthProvider.google,
      redirectTo: kIsWeb ? null : redirect,
    );
    if (!ok) throw const AuthFailure(AuthFailureKind.cancelled);
    final state = await _auth.onAuthStateChange
        .firstWhere((s) => s.event == sb.AuthChangeEvent.signedIn)
        .timeout(const Duration(minutes: 5));
    final user = map(state.session?.user);
    if (user == null) throw unknownAuthFailure('google page gave no user');
    return _signedIn(user);
  }

  @override
  Future<AppUser> signInWithApple() => _run(() async {
        final raw = _nonce();
        final cred = await SignInWithApple.getAppleIDCredential(
          // The email too: one account per email (ADR-0050) needs it to
          // match a Google or email sign-in (M25). Apple gives both only on
          // the first sign-in.
          scopes: [
            AppleIDAuthorizationScopes.email,
            AppleIDAuthorizationScopes.fullName,
          ],
          nonce: sha256.convert(utf8.encode(raw)).toString(),
        );
        final token = cred.identityToken;
        if (token == null) throw unknownAuthFailure('apple gave no token');
        final r = await _auth.signInWithIdToken(
          provider: sb.OAuthProvider.apple,
          idToken: token,
          nonce: raw,
        );
        // Apple hands over the name only on the very first sign-in.
        final name = clampRunes(
            [cred.givenName, cred.familyName].whereType<String>().join(' ').trim(),
            kMaxNameLength);
        if (name.isNotEmpty && (map(r.user)?.displayName ?? '').isEmpty) {
          // Apple never sends it again: a blip here must not lose it, nor
          // fail a sign-in that already worked (M26). Three tries; after
          // that the name sheet asks.
          // Only the save is retried: afterSignIn's own refusal must reach
          // the screen.
          for (var attempt = 0; attempt < 3; attempt++) {
            try {
              await _auth.updateUser(sb.UserAttributes(data: {'display_name': name}));
            } on sb.AuthException catch (e, st) {
              if (attempt == 2) {
                reportFailure('apple name not saved', e, st);
                break;
              }
              await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
              continue;
            }
            return _signedIn(AppUser(uid: r.user!.id, displayName: name));
          }
        }
        return _signedIn(map(r.user)!);
      });

  @override
  Future<void> resendConfirmation(String email) =>
      _run(() => _auth.resend(type: sb.OtpType.signup, email: email.trim()));

  @override
  Future<void> sendPasswordReset(String email) =>
      _run(() => _auth.resetPasswordForEmail(email.trim()));

  @override
  Future<void> signOut() => _run(() async {
        unawaited(google?.signOut());
        await _auth.signOut();
      });

  @override
  Future<void> updateDisplayName(String displayName) =>
      _run(() => _auth.updateUser(sb.UserAttributes(
          data: {'display_name': clampRunes(displayName.trim(), kMaxNameLength)})));

  /// The Auth user goes inside `delete_my_account` (one transaction with the
  /// rest), so there is nothing left to delete here.
  @override
  Future<void> deleteAccount() => _run(() => _auth.signOut());

  /// Supabase needs no fresh login to delete (the server function checks the
  /// session), so only a password account is asked to prove itself.
  @override
  Future<void> reauthenticate({String? password}) => _run(() async {
        final email = _auth.currentUser?.email;
        if (password == null || email == null || email.isEmpty) return;
        await _auth.signInWithPassword(email: email, password: password);
      });

  static String _nonce([int length = 32]) {
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }
}

/// Supabase error codes onto the app's own [AuthFailure] kinds.
AuthFailure authFailureFromSupabase(sb.AuthException e) {
  final code = e.code ?? '';
  final kind = switch (code) {
    'invalid_credentials' => AuthFailureKind.invalidCredentials,
    'user_already_exists' || 'email_exists' => AuthFailureKind.emailInUse,
    'weak_password' => AuthFailureKind.weakPassword,
    'email_address_invalid' || 'validation_failed' => AuthFailureKind.invalidEmail,
    'provider_disabled' ||
    'signup_disabled' ||
    'email_provider_disabled' =>
      AuthFailureKind.signInDisabled,
    'over_email_send_rate_limit' ||
    'over_request_rate_limit' =>
      AuthFailureKind.tooSoon,
    'session_expired' || 'reauthentication_needed' => AuthFailureKind.requiresRecentLogin,
    _ => e.statusCode == null ? AuthFailureKind.network : AuthFailureKind.unknown,
  };
  return AuthFailure(kind);
}
