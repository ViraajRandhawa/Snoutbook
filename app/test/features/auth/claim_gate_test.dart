import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pawid/data/auth/app_user.dart';
import 'package:pawid/data/supabase/legacy_claim.dart';
import 'package:pawid/features/auth/application/auth_controller.dart';
import 'package:pawid/features/auth/application/claim_gate.dart';

class _Session implements ClaimSession {
  @override
  bool signedIn = true;

  @override
  String? get uid => signedIn ? 'u1' : null;

  @override
  Future<String?> accessToken() async => signedIn ? 'supabase-token' : null;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> signOut() async => signedIn = false;
}

class _Store implements ClaimStore {
  bool done = false;

  @override
  Future<bool> isDone() async => done;

  @override
  Future<void> markDone() async => done = true;
}

Future<String?> _token() async => 'firebase-token';

const _apple =
    LegacyAccount(
        uid: 'old',
        anonymous: false,
        providers: ['apple.com'],
        idToken: _token);
const _asha = AppUser(uid: 'u1', displayName: 'Asha');

/// The claim service: [status] for each call; null hangs.
class _Service {
  int? status = 200;
  int calls = 0;

  /// When set, every call waits for it.
  Completer<http.Response>? hold;

  http.Client get client => MockClient((_) {
        calls++;
        if (hold case final h?) return h.future;
        final s = status;
        if (s == null) return Completer<http.Response>().future;
        return Future.value(http.Response(jsonEncode({'claimed': 3}), s));
      });
}

void main() {
  late _Store store;
  late _Service service;

  LegacyClaim claim(
          {bool signedIn = true,
          bool done = false,
          Duration timeout = const Duration(seconds: 12)}) =>
      LegacyClaim(
        readLegacy: () async => _apple,
        session: _Session()..signedIn = signedIn,
        aiBaseUrl: 'https://ai.test',
        store: store,
        client: service.client,
        done: done,
        timeout: timeout,
      );

  ProviderContainer gate(LegacyClaim? c, {AppUser? user = _asha}) {
    final container = ProviderContainer(overrides: [
      legacyClaimProvider.overrideWithValue(c),
      currentUserProvider.overrideWithValue(user),
    ]);
    addTearDown(container.dispose);
    container.listen(claimGateProvider, (_, _) {});
    return container;
  }

  setUp(() {
    store = _Store();
    service = _Service();
  });

  test('no claim in this build, or signed out: nothing waits', () {
    expect(gate(null).read(claimGateProvider), ClaimGate.settled);
    expect(gate(claim(), user: null).read(claimGateProvider), ClaimGate.settled);
  });

  testWidgets('signed in: Finishing setup until the claim is done (M30)',
      (tester) async {
    final c = gate(claim());
    expect(c.read(claimGateProvider), ClaimGate.settling);
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.settled);
    expect(service.calls, 1);
  });

  testWidgets("the launch's run is waited for, not started twice", (tester) async {
    final legacy = claim();
    unawaited(legacy.run());
    final c = gate(legacy);
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.settled);
    expect(service.calls, 1);
  });

  testWidgets('the service down: Try again, which can then get through',
      (tester) async {
    service.status = 503;
    final c = gate(claim());
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.failed);
    service.status = 200;
    c.read(claimGateProvider.notifier).retry();
    expect(c.read(claimGateProvider), ClaimGate.settling);
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.settled);
  });

  testWidgets('a claim that can never work (401, 404): settled, not locked out (M1)',
      (tester) async {
    for (final status in [401, 404]) {
      store = _Store();
      service.status = status;
      final c = gate(claim());
      await tester.pump();
      expect(c.read(claimGateProvider), ClaimGate.settled, reason: '$status');
      expect(store.done, isTrue);
    }
  });

  testWidgets('a stalled network: Try again after the wait, no endless splash (L20)',
      (tester) async {
    service.status = null;
    final c = gate(claim());
    await tester.pump(const Duration(seconds: 5));
    expect(c.read(claimGateProvider), ClaimGate.settling);
    await tester.pump(kClaimWait);
    expect(c.read(claimGateProvider), ClaimGate.failed);
  });

  test('settled on this phone already: no Finishing setup at all', () {
    final c = gate(claim(done: true));
    expect(c.read(claimGateProvider), ClaimGate.settled);
    expect(service.calls, 0);
  });

  testWidgets('a claim that gets through after the wait lets the person in',
      (tester) async {
    service.hold = Completer();
    final c = gate(claim(timeout: const Duration(seconds: 40)));
    await tester.pump(kClaimWait + const Duration(seconds: 1));
    expect(c.read(claimGateProvider), ClaimGate.failed);
    service.hold!.complete(http.Response(jsonEncode({'claimed': 3}), 200));
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.settled);
    expect(store.done, isTrue);
  });

  testWidgets('the app has a user the claim sees signed out: not settled',
      (tester) async {
    final c = gate(claim(signedIn: false));
    await tester.pump();
    expect(c.read(claimGateProvider), ClaimGate.failed);
    expect(service.calls, 0);
  });
}
