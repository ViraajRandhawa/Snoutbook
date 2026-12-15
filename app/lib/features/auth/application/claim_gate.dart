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

  @override
  ClaimGate build() {
    final claim = ref.watch(legacyClaimProvider);
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    // Not the cutover build, or signed out: signing in runs the claim.
    if (claim == null || uid == null) return ClaimGate.settled;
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
    Future<ClaimOutcome> outcome() async {
      // The launch's run if it is still going, so the check isn't made twice.
      var r = await (running ?? claim.run());
      // That run began signed out: look again now that someone is signed in.
      if (r.outcome == ClaimOutcome.needsSignIn) r = await claim.run();
      return r.outcome;
    }

    ClaimOutcome done;
    try {
      done = await outcome().timeout(kClaimWait);
    } on Object {
      done = ClaimOutcome.later;
    }
    if (attempt != _attempt || !ref.mounted) return;
    // "later" is offline, the service busy or no token: nothing moved yet.
    // Anything else is final for this account (signInInstead included: that
    // claim never moves rows into this one).
    state = done == ClaimOutcome.later ? ClaimGate.failed : ClaimGate.settled;
  }
}
