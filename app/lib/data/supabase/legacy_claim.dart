import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../core/errors/crash_reporter.dart' show reportFailure;
import '../auth/auth_repository.dart';

// The cutover build's one job left on Firebase (ADR-0049 § 8): take over the
// account this phone had there. The loader copied every Firebase account to
// a placeholder; `POST /v1/migrate/claim` moves the placeholder's rows to the
// Supabase user signed in now, once the service has checked the old Firebase
// ID token. The build after the cutover drops this file and `firebase_auth`.

/// The Firebase account found on this phone.
class LegacyAccount {
  const LegacyAccount({
    required this.uid,
    required this.anonymous,
    required this.providers,
    required this.idToken,
  });

  final String uid;
  final bool anonymous;

  /// Firebase provider ids: `apple.com`, `google.com`, `password`.
  final List<String> providers;
  final Future<String?> Function() idToken;
}

/// What the claim needs from the Supabase session.
abstract class ClaimSession {
  bool get signedIn;

  /// Who is signed in now; null when nobody is.
  String? get uid;
  Future<String?> accessToken();

  /// A fresh token, so `app_metadata` copied by the claim (admin) shows.
  Future<void> refresh();
  Future<void> signOut();
}

class SupabaseClaimSession implements ClaimSession {
  SupabaseClaimSession(this._auth);

  final sb.GoTrueClient _auth;

  @override
  bool get signedIn => _auth.currentSession != null;

  @override
  String? get uid => _auth.currentSession?.user.id;

  @override
  Future<String?> accessToken() async {
    final s = _auth.currentSession;
    if (s == null) return null;
    if (s.isExpired) await _auth.refreshSession();
    return _auth.currentSession?.accessToken;
  }

  @override
  Future<void> refresh() => _auth.refreshSession();

  @override
  Future<void> signOut() => _auth.signOut();
}

/// Remembers that this phone's claim is settled, so it runs once.
abstract class ClaimStore {
  Future<bool> isDone();
  Future<void> markDone();
}

class PrefsClaimStore implements ClaimStore {
  static const key = 'legacyClaimDone';

  @override
  Future<bool> isDone() async =>
      (await SharedPreferences.getInstance()).getBool(key) ?? false;

  @override
  Future<void> markDone() async =>
      (await SharedPreferences.getInstance()).setBool(key, true);
}

enum ClaimOutcome {
  /// No Firebase account here, only an old guest, or it was claimed already.
  nothing,

  /// The old account's rows are now this user's.
  claimed,

  /// The old account signed in with Apple, Google or email: the person signs
  /// in with that, and the claim runs then.
  needsSignIn,

  /// The old account has its own sign-in on Supabase (loaded from the Auth
  /// export) and someone else is signed in now: sign in with that instead.
  signInInstead,

  /// Offline, the service busy, or a token not to be had: next launch tries
  /// again.
  later,

  /// The old account can't be brought over from this phone, and asking again
  /// won't change that: the old token is refused (disabled or deleted Firebase
  /// user), there's none, or this server has no claim. Final, like [claimed]:
  /// the person goes on with the new account (a later claim would delete what
  /// it writes), and the report lets ops move the old rows by hand.
  gaveUp,
}

@immutable
class ClaimResult {
  const ClaimResult(this.outcome, {this.moved = 0, this.providers = const []});

  final ClaimOutcome outcome;
  final int moved;
  final List<String> providers;

  @override
  String toString() => 'ClaimResult($outcome, $moved)';
}

class LegacyClaim {
  LegacyClaim({
    required this.readLegacy,
    required this.session,
    required this.aiBaseUrl,
    http.Client? client,
    ClaimStore? store,
    this._done = false,
    this.timeout = const Duration(seconds: 12),
    this.prefs = SharedPreferences.getInstance,
  })  : _client = client ?? http.Client(),
        _store = store ?? PrefsClaimStore();

  final Future<LegacyAccount?> Function() readLegacy;
  final ClaimSession session;
  final String aiBaseUrl;
  final http.Client _client;
  final ClaimStore _store;
  final Duration timeout;

  /// Where this phone keeps what somebody chose.
  final Future<SharedPreferences> Function() prefs;

  /// The last outcome, for the sign-in screen's note.
  final ValueNotifier<ClaimResult?> last = ValueNotifier(null);

  Future<ClaimResult>? _running;
  bool _done;

  /// Known settled on this phone already (moved, or nothing to move): no
  /// need to wait for a run. `main` reads it before the first frame.
  bool get done => _done;

  Future<void> _markDone() async {
    _done = true;
    await _store.markDone();
  }

  /// The run under way, if any (the launch's), so a check can wait for it
  /// instead of starting another.
  Future<ClaimResult>? get running => _running;

  /// Claims the old account if there is one. Never throws. A call while one
  /// is under way waits for it and then looks again (somebody may have signed
  /// in meanwhile).
  Future<ClaimResult> run() async {
    final before = _running;
    final next = before == null ? _claim() : before.then((_) => _claim());
    _running = next;
    try {
      return await next;
    } finally {
      if (identical(_running, next)) _running = null;
    }
  }

  Future<ClaimResult> _claim() async {
    ClaimResult r;
    try {
      r = await _run();
    } on Object {
      r = const ClaimResult(ClaimOutcome.later);
    }
    last.value = r;
    return r;
  }

  /// For [SupabaseAuthRepository.afterSignIn]: claims after a sign-in, and
  /// when the old account must be signed into instead, signs this one out and
  /// fails the sign-in so the screen says which one.
  Future<void> afterSignIn() async {
    final r = await run();
    if (r.outcome == ClaimOutcome.signInInstead) {
      try {
        await session.signOut();
      } on Object {
        // Signed out or not, the sign-in is refused below.
      }
      throw AuthFailure(AuthFailureKind.useEarlierSignIn, providers: r.providers);
    }
  }

  Future<ClaimResult> _run() async {
    if (await _store.isDone()) {
      _done = true;
      return const ClaimResult(ClaimOutcome.nothing);
    }
    final old = await readLegacy();
    // Old guests had nothing brought over (ADR-0050): they just sign in.
    if (old == null || old.anonymous) {
      await _markDone();
      return const ClaimResult(ClaimOutcome.nothing);
    }
    if (!session.signedIn) {
      return ClaimResult(ClaimOutcome.needsSignIn, providers: old.providers);
    }
    final firebaseToken = await old.idToken().timeout(timeout);
    if (firebaseToken == null) return _giveUp('no old token');
    // Before the request: someone else may be signed in when it ends.
    final uid = session.uid;
    var res = await _post(firebaseToken);
    if (res == null) return const ClaimResult(ClaimOutcome.later);
    if (res.statusCode == 401) {
      // This app's session or the old token: the same 401. With a fresh
      // session, a second one is the old token, and that won't change.
      await session.refresh();
      res = await _post(firebaseToken);
      if (res == null) return const ClaimResult(ClaimOutcome.later);
    }
    switch (res.statusCode) {
      case 200:
        final moved = (jsonDecode(res.body) as Map)['claimed'];
        try {
          if (uid != null) await _carryChoices(old.uid, uid);
          await _markDone();
        } on Object catch (e) {
          // The account has moved all the same. Not done: the next start asks
          // again, hears so, and copies them then.
          reportFailure('old choices', e);
        }
        try {
          await session.refresh();
        } on Object {
          // The next refresh brings the copied metadata anyway.
        }
        return ClaimResult(ClaimOutcome.claimed, moved: moved is num ? moved.toInt() : 0);
      case 409:
        return ClaimResult(ClaimOutcome.signInInstead, providers: old.providers);
      // Busy, down or slow: next launch, or Try again.
      case final s when s >= 500 || s == 408 || s == 429:
        return const ClaimResult(ClaimOutcome.later);
      // 401 twice, 404 (no claimer here), any other refusal: final (M1 of
      // sb15's #181 review: Try again forever was a lockout).
      case final s:
        return _giveUp('HTTP $s');
    }
  }

  /// What the person chose in the old app is kept on this phone under the old
  /// id, and would count as never chosen under the new one: everything on.
  /// What they chose under the new id already is left alone.
  Future<void> _carryChoices(String from, String to) async {
    final p = await prefs();
    Future<void> put(String key, bool? value) async {
      if (value == null || p.getBool(key) != null) return;
      if (!await p.setBool(key, value)) throw StateError('not stored');
    }

    await put('trainingOk.$to', p.getBool('trainingOk.$from'));

    if (p.getBool('push.$from.asked') != true ||
        p.getBool('push.$to.asked') == true) {
      return;
    }
    const kinds = ['nearNew', 'nearSeen', 'dogScanned'];
    // The kinds the old app didn't have start as off for somebody who wanted
    // none of the ones it had.
    if (kinds.every((kind) => p.getBool('push.$from.$kind') != true)) {
      await put('push.$to.comments', false);
      await put('push.$to.weekly', false);
    }
    // `asked` last: with it, the choices count as made.
    for (final kind in [...kinds, 'asked']) {
      await put('push.$to.$kind', p.getBool('push.$from.$kind'));
    }
  }

  /// POSTs the claim; null when there's no session token to send.
  Future<http.Response?> _post(String firebaseToken) async {
    final access = await session.accessToken();
    if (access == null) return null;
    return _client
        .post(
          Uri.parse('$aiBaseUrl/v1/migrate/claim'),
          headers: {
            'Authorization': 'Bearer $access',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'firebaseIdToken': firebaseToken}),
        )
        .timeout(timeout);
  }

  Future<ClaimResult> _giveUp(String why) async {
    await _markDone();
    reportFailure('legacy claim', StateError('old account not brought over: $why'));
    return const ClaimResult(ClaimOutcome.gaveUp);
  }
}

/// "Apple", "Google", "your email", or "Apple or Google"; null for none.
String? earlierSignInLabel(List<String> providers) {
  final names = <String>[
    for (final p in providers)
      switch (p) {
        'apple.com' => 'Apple',
        'google.com' => 'Google',
        'password' => 'your email',
        _ => '',
      },
  ].where((n) => n.isNotEmpty).toSet().toList();
  if (names.isEmpty) return null;
  return names.join(' or ');
}

/// The claim, in the cutover build only (main() overrides it).
final legacyClaimProvider = Provider<LegacyClaim?>((ref) => null);
