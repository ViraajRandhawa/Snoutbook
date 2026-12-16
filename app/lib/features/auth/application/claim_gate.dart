import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/supabase/legacy_claim.dart';
import 'auth_controller.dart';

/// Where moving the old Firebase account over stands for the person signed
/// in (M30, L20).
enum ClaimGate { settled, settling, failed }

/// How long "Finishing setup" waits before it offers Try again.
const kClaimWait = Duration(seconds: 15);

/// The claim (claim_legacy_account) moves the old account in by deleting
/// what the new one has written: profile, consents, scores, meets. So until
/// it has settled, the router keeps a signed-in person on /finishing, ahead
/// of the 18+ question and every screen that writes. The app no longer waits
/// for it before the first frame, so a stalled network shows Try again
/// instead of a splash that never ends.
final claimGateProvider =
    NotifierProvider<ClaimGateNotifier, ClaimGate>(ClaimGateNotifier.new);

class ClaimGateNotifier extends Notifier<ClaimGate> {
  var _attempt = 0;
  String? _uid;

  @override
  ClaimGate build() {
    final claim = ref.watch(legacyClaimProvider);
    final uid = _uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    // Not the cutover build, signed out (signing in runs the claim), or
    // already settled on this phone.
    if (claim == null || uid == null || claim.done) return ClaimGate.settled;
    unawaited(_settle(claim, claim.running, ++_attempt));
    return ClaimGate.settling;
  }

  /// Tries the claim again after it failed or took too long.
  void retry() {
    final claim = ref.read(legacyClaimProvider);
    if (claim == null || state != ClaimGate.failed) return;
    state = ClaimGate.settling;
    unawaited(_settle(claim, null, ++_attempt));
  }

  Future<void> _settle(
      LegacyClaim claim, Future<ClaimResult>? running, int attempt) async {
    final uid = _uid;
    Future<ClaimGate> outcome() async {
      try {
        // The launch's run if it is still going, so the check isn't made
        // twice.
        var r = await (running ?? claim.run());
        // That run began signed out: look again now that someone is in.
        if (r.outcome == ClaimOutcome.needsSignIn) r = await claim.run();
        return switch (r.outcome) {
          // Offline, the service busy or no token: nothing moved yet. Still
          // signed out to the claim while the app has a user: not yet either.
          ClaimOutcome.later || ClaimOutcome.needsSignIn => ClaimGate.failed,
          // Final for this account (signInInstead too: that claim never
          // moves rows into this one; gaveUp: it never will).
          _ => ClaimGate.settled,
        };
      } on Object {
        return ClaimGate.failed;
      }
    }

    final answer = outcome();
    ClaimGate done;
    try {
      done = await answer.timeout(kClaimWait);
    } on TimeoutException {
      done = ClaimGate.failed;
      // The claim goes on past the wait (its own timeouts add up to more):
      // when it does get through, so does the person, without a tap.
      unawaited(answer.then((late) {
        if (late == ClaimGate.settled &&
            ref.mounted &&
            _uid == uid &&
            state != ClaimGate.settled) {
          state = ClaimGate.settled;
        }
      }));
    }
    if (attempt != _attempt || !ref.mounted) return;
    state = done;
  }
}
