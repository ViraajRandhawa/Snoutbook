import 'dart:math' as math;
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../../core/errors/crash_reporter.dart';
import '../auth/auth_repository.dart';

/// "Something went wrong" for the person, and [what] happened for the crash
/// reports (BUG-038).
AuthFailure unknownAuthFailure(String what, [Object? error, StackTrace? stack]) {
  reportFailure('auth: $what', error ?? StateError(what), stack);
  return const AuthFailure(AuthFailureKind.unknown);
}

/// The phone's own Google sign-in sheet (sb31). It replaces the browser flow,
/// which left the app for a Google page naming `<project>.supabase.co` and
/// came back through a redirect. Here nothing leaves the app and Google shows
/// the consent screen's own name ("Snoutbook").
abstract class GoogleIdTokens {
  /// An ID token for the account the person picks, and the nonce whose
  /// SHA-256 it carries (passed to Supabase as is), new for every sign-in
  /// (security L8). Throws an [AuthFailure] ([AuthFailureKind.cancelled]
  /// when they back out).
  Future<({String token, String nonce})> idToken();

  /// Forgets the picked account, so the next sign-in offers the choice again.
  Future<void> signOut();
}

/// [GoogleIdTokens] on `google_sign_in` 7. Its `initialize` may run only once
/// and takes the nonce, so each sign-in gives the platform plugin a new nonce
/// through its own `init`, which only stores it (Android) or also sets the
/// client ids again (iOS) (security L8: one nonce per app run let a caught
/// token be replayed).
class NativeGoogle implements GoogleIdTokens {
  NativeGoogle({required this.serverClientId, this.clientId});

  /// The web client: the ID token's audience (Supabase's Google client).
  final String serverClientId;

  /// The iOS client (null on Android, which needs only [serverClientId]).
  final String? clientId;

  /// The nonce `initialize` needs; each sign-in replaces it.
  final String _firstNonce = randomNonce();

  Future<void>? _ready;

  Future<void> _init() => _ready ??= _initialize();

  Future<void> _initialize() async {
    try {
      await GoogleSignIn.instance.initialize(
        clientId: clientId,
        serverClientId: serverClientId,
        nonce: _hash(_firstNonce),
      );
    } on Object {
      _ready = null; // tried again on the next tap
      rethrow;
    }
  }

  @override
  Future<({String token, String nonce})> idToken() async {
    try {
      await _init();
      final nonce = randomNonce();
      try {
        await GoogleSignInPlatform.instance.init(InitParameters(
          clientId: clientId,
          serverClientId: serverClientId,
          nonce: _hash(nonce),
        ));
      } on GoogleSignInException {
        rethrow;
      } on Object catch (e, st) {
        throw unknownAuthFailure('google init', e, st);
      }
      final account = await GoogleSignIn.instance
          .authenticate(scopeHint: const ['email', 'profile']);
      final token = account.authentication.idToken;
      if (token == null || token.isEmpty) {
        throw unknownAuthFailure('google gave no token');
      }
      return (token: token, nonce: nonce);
    } on GoogleSignInException catch (e, st) {
      final kind = googleFailure(e.code, e.description);
      if (kind == AuthFailureKind.unknown) {
        throw unknownAuthFailure('google ${e.code.name}', e, st);
      }
      throw AuthFailure(kind);
    }
  }

  static String _hash(String raw) => sha256.convert(utf8.encode(raw)).toString();

  @override
  Future<void> signOut() async {
    if (_ready == null) return;
    try {
      await GoogleSignIn.instance.signOut();
    } on Object {
      // Only the account picker's memory: nothing to tell anyone.
    }
  }
}

/// Google's own sheet on this phone; null on the web and desktops, which
/// keep the browser flow. Android needs only the web client.
GoogleIdTokens? nativeGoogleHere({required String web, required String ios}) {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS => NativeGoogle(clientId: ios, serverClientId: web),
    TargetPlatform.android => NativeGoogle(serverClientId: web),
    _ => null,
  };
}

/// `google_sign_in`'s failure codes onto the app's own kinds. It has no code
/// for "offline"; the platform's message names the network, so that is read
/// too, and the person is told to check their connection rather than
/// "something went wrong" (L15).
AuthFailureKind googleFailure(GoogleSignInExceptionCode code,
        [String? description]) =>
    switch (code) {
      GoogleSignInExceptionCode.canceled ||
      GoogleSignInExceptionCode.interrupted =>
        AuthFailureKind.cancelled,
      _ when _offline(description) => AuthFailureKind.network,
      _ => AuthFailureKind.unknown,
    };

/// Android says "network error"; iOS says "The Internet connection appears
/// to be offline." (NSURLErrorDomain -1009).
bool _offline(String? description) {
  final d = (description ?? '').toLowerCase();
  return const ['network', 'offline', 'internet connection', '-1009']
      .any(d.contains);
}

/// 32 random characters from a URL-safe alphabet.
String randomNonce([int length = 32]) {
  const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
  final r = math.Random.secure();
  return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
}

