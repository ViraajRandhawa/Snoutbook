import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/env/backend.dart';
import '../../../core/router/app_router.dart';
import 'auth_controller.dart';
import 'email_otp_signup.dart';

/// Parsed `com.snoutbook.app://login-callback` email auth link.
typedef EmailAuthLink = ({String tokenHash, sb.OtpType type});

Map<String, String> _linkParams(Uri uri) => <String, String>{
      if (uri.fragment.isNotEmpty) ...Uri.splitQueryString(uri.fragment),
      ...uri.queryParameters,
    };

bool _isCallback(Uri uri) =>
    uri.scheme == 'com.snoutbook.app' && uri.host == 'login-callback';

/// Parses `token_hash` and `type` from either the URL fragment or query string
/// of a `com.snoutbook.app://login-callback` link (T11 PR 2).
EmailAuthLink? parseEmailAuthLink(Uri uri) {
  if (!_isCallback(uri)) return null;
  final params = _linkParams(uri);
  final tokenHash = (params['token_hash'] ?? '').trim();
  if (tokenHash.isEmpty) return null;
  final type = switch (params['type']) {
    'magiclink' => sb.OtpType.magiclink,
    'signup' => sb.OtpType.signup,
    'email' => sb.OtpType.email,
    _ => null,
  };
  if (type == null) return null;
  return (tokenHash: tokenHash, type: type);
}

/// True when a `com.snoutbook.app://login-callback` link carries an OAuth
/// browser-fallback result (`code`, `access_token`, or an `error`).
bool isOAuthCallbackLink(Uri uri) {
  if (!_isCallback(uri)) return false;
  final params = _linkParams(uri);
  return const ['code', 'access_token', 'error', 'error_description']
      .any((k) => (params[k] ?? '').trim().isNotEmpty);
}

/// True when the link was never judged: no network, or the server didn't
/// answer. The link itself may be fine.
bool _unreachable(Object e) =>
    e is sb.AuthRetryableFetchException ||
    e is ClientException ||
    e is TimeoutException;

/// Calls [verify] for an email auth link (or [onOAuth] for a browser-fallback
/// OAuth callback carrying `code` / `access_token`) and reports success.
///
/// [onSignUp] runs after a verified sign-up link, before [onSuccess]. Supabase
/// keeps the password of the first sign-up with an address, which may be
/// somebody else's, so the owner of the mailbox sets it again (the website's
/// link page does the same). [onOffline] is told when the link could not be
/// checked at all; without it that counts as expired.
Future<bool> handleEmailAuthUri(
  Uri uri, {
  required Future<void> Function(String tokenHash, sb.OtpType type) verify,
  Future<void> Function(Uri uri)? onOAuth,
  Future<void> Function()? onSignUp,
  required void Function() onSuccess,
  required void Function() onExpired,
  void Function()? onOffline,
}) async {
  void failed(Object e) =>
      onOffline != null && _unreachable(e) ? onOffline() : onExpired();
  final parsed = parseEmailAuthLink(uri);
  if (parsed != null) {
    try {
      await verify(parsed.tokenHash, parsed.type);
    } on Object catch (e) {
      failed(e);
      return false;
    }
    if (parsed.type == sb.OtpType.signup) {
      try {
        await onSignUp?.call();
      } on Object catch (_) {
        // The link worked and is used up: they are in, whatever could not be
        // kept on the phone.
      }
    }
    onSuccess();
    return true;
  }
  if (!isOAuthCallbackLink(uri)) return false;
  final params = _linkParams(uri);
  final hasError = (params['error'] ?? '').trim().isNotEmpty ||
      (params['error_description'] ?? '').trim().isNotEmpty;
  if (hasError || onOAuth == null) {
    if (hasError) onExpired();
    return false;
  }
  try {
    await onOAuth(uri);
    onSuccess();
    return true;
  } on Object catch (e) {
    failed(e);
    return false;
  }
}

/// Listens for incoming `com.snoutbook.app://login-callback` links on mobile
/// Supabase builds and verifies `token_hash` (or finishes OAuth fallback)
/// directly (T11 PR 2).
final emailLinkListenerProvider = Provider<void>((ref) {
  if (!kSupabase || kIsWeb) return;
  final links = AppLinks();
  final auth = sb.Supabase.instance.client.auth;
  // The stream repeats the launch link on some app_links versions; a second
  // verify of a one-use token would report it expired.
  final handled = <Uri>{};
  Future<void> onUri(Uri uri) async {
    if (!handled.add(uri)) return;
    await handleEmailAuthUri(
      uri,
      verify: (hash, type) => auth.verifyOTP(tokenHash: hash, type: type),
      onOAuth: (u) => auth.getSessionFromUrl(u),
      onSignUp: () => ref.read(pendingPasswordProvider.notifier).set(true),
      onSuccess: () => ref.invalidate(authControllerProvider),
      onExpired: () => ref.read(routerProvider).go('/email-link-error'),
      onOffline: () {
        // Not used up: tapping the same link again must work.
        handled.remove(uri);
        ref.read(routerProvider).go('/email-link-error?offline=1');
      },
    );
  }

  unawaited(links.getInitialLink().then<void>((uri) async {
    if (uri != null) await onUri(uri);
  }).catchError((Object _) {}));
  final sub = links.uriLinkStream.listen(
    (uri) => unawaited(onUri(uri)),
    onError: (Object _) {},
  );
  ref.onDispose(sub.cancel);
});
