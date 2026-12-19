import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/env/backend.dart';
import '../../../core/router/app_router.dart';
import 'auth_controller.dart';

/// Parsed `com.snoutbook.app://login-callback` email auth link.
typedef EmailAuthLink = ({String tokenHash, sb.OtpType type});

/// Parses `token_hash` and `type` from either the URL fragment or query string
/// of a `com.snoutbook.app://login-callback` link (T11 PR 2).
EmailAuthLink? parseEmailAuthLink(Uri uri) {
  if (uri.scheme != 'com.snoutbook.app' || uri.host != 'login-callback') {
    return null;
  }
  final params = <String, String>{
    if (uri.fragment.isNotEmpty) ...Uri.splitQueryString(uri.fragment),
    ...uri.queryParameters,
  };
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

/// Calls [verify] for an email auth link and reports whether it succeeded.
Future<bool> handleEmailAuthUri(
  Uri uri, {
  required Future<void> Function(String tokenHash, sb.OtpType type) verify,
  required void Function() onSuccess,
  required void Function() onExpired,
}) async {
  final parsed = parseEmailAuthLink(uri);
  if (parsed == null) return false;
  try {
    await verify(parsed.tokenHash, parsed.type);
    onSuccess();
    return true;
  } on Object {
    onExpired();
    return false;
  }
}

/// Listens for incoming `com.snoutbook.app://login-callback` links on mobile
/// Supabase builds and verifies `token_hash` directly (T11 PR 2).
final emailLinkListenerProvider = Provider<void>((ref) {
  if (!kSupabase || kIsWeb) return;
  final links = AppLinks();
  final auth = sb.Supabase.instance.client.auth;
  Future<void> onUri(Uri uri) async {
    await handleEmailAuthUri(
      uri,
      verify: (hash, type) => auth.verifyOTP(tokenHash: hash, type: type),
      onSuccess: () => ref.invalidate(authControllerProvider),
      onExpired: () => ref.read(routerProvider).go('/email-link-error'),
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
