// LIVE end-to-end loop, driven through the app's own UI, for SEVERAL dogs.
//
// !! MAC + SIMULATOR + LIVE DEV PROJECT ONLY (ADR-0017) !!
//
// The question this answers is the product's whole premise, and it is not the
// one `smoke_pipeline.py` or `crossphoto_eval.py` answer. Those drive the
// pipeline directly. This drives **the app**: the real registration wizard, the
// real image pipeline, the real Storage upload, the real Firestore batch, the
// real index calls, and then the real scan screen — against the deployed
// service. Everything a person's phone would do.
//
//   for each dog:
//     register it through the wizard using N photos
//     then scan a photo of that dog THAT WAS NEVER REGISTERED
//     and ask whether the card names the right dog
//
// Photos come from `scripts/fetch_eval_dogs.py`'s set. The iOS simulator shares
// the macOS filesystem, so the test reads them straight off disk.
//
//     flutter test integration_test/live_register_scan_loop_test.dart \
//       -d <simulator-id> --dart-define=ENV=dev --dart-define=AI_BASE_URL=...
//
// To retry only the scan half against dogs a previous run registered, add
// `--dart-define=RUN_ID=<the run id printed in the dog names>`. Use it: dogs
// cannot be deleted, so re-registering to debug a scan both litters the project
// and quietly makes the gallery easier, because a dog present twice has two
// chances to match.
//
// It WRITES REAL DOGS to the dev project, named `TEST <dog> <run-id>`. Dogs
// cannot be deleted (firestore.rules: identities are archived, never removed),
// so the names are deliberately greppable and the run id makes reruns
// distinguishable.
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:integration_test/integration_test.dart';

import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/auth/firebase_auth_repository.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/firebase_options.dart';
import 'package:pawid/main.dart';

const _root =
    '/private/tmp/claude-501/-Users-navneetrandhawa-PawID/fd806edd-8846-4548-9c98-75f58ddd3eeb/scratchpad/dogset';

const _email = 'pawid-tester@example.com';
/// Never written in the repo: pass --dart-define=TEST_PASSWORD=...
const _password = String.fromEnvironment('TEST_PASSWORD');

/// Dogs to put through the loop. Chosen to be hard on purpose: `champ` and
/// `commander` are both German Shepherds, so a system that only encodes
/// "breed and colour" will confuse them and we will see it.
const _dogs = <String>['buddy', 'champ', 'commander', 'barney'];

/// Photos enrolled per dog. Matches what a real registrant is nudged toward.
const _enrolCount = 3;

/// Held-out photos scanned per dog. Each scan is a real round-trip to a
/// cold-startable Cloud Run service, so this trades wall-clock for statistical
/// honesty; 4 is about the most that fits a sane run length.
const _probeCap = 4;

/// Re-run the scan half against dogs a previous run already registered:
/// `--dart-define=RUN_ID=83149`. Dogs cannot be deleted (identities are
/// archived, never removed), so re-registering to retry a scan would litter the
/// project with duplicates of the same animal — which would also quietly make
/// the gallery easier, since a dog present twice is a dog with more chances to
/// match. Empty means "register from scratch".
const _existingRunId = String.fromEnvironment('RUN_ID');

/// Narrow a re-run to one dog: `--dart-define=ONLY_DOG=champ`. For chasing a
/// single bad scan without paying for fifteen good ones.
const _onlyDog = String.fromEnvironment('ONLY_DOG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    if (_password.isEmpty) fail('pass --dart-define=TEST_PASSWORD=...');
    await FirebaseAuth.instance.signOut();
    await FirebaseAuth.instance
        .signInWithEmailAndPassword(email: _email, password: _password);
    debugPrint('LOOP: signed in as ${FirebaseAuth.instance.currentUser?.uid}');
  });

  testWidgets('register N dogs through the UI, then scan unseen photos',
      (tester) async {
    final runId = _existingRunId.isNotEmpty
        ? _existingRunId
        : DateTime.now().millisecondsSinceEpoch.toString().substring(8);

    // Photos are queued; every imageCaptureProvider call takes the next one.
    // That single seam drives BOTH the wizard's "Gallery" button and the scan
    // screen's picker, which is what lets one test cover the whole loop.
    final queue = <Uint8List>[];
    final container = ProviderContainer(overrides: [
      authRepositoryProvider
          .overrideWithValue(FirebaseAuthRepository(FirebaseAuth.instance)),
      ageConfirmationRepositoryProvider
          .overrideWithValue(const PreconfirmedAgeConfirmationRepository()),
      imageCaptureProvider.overrideWithValue(
        (ImageSource _) async => queue.isEmpty ? null : queue.removeAt(0),
      ),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const PawIdApp()),
    );
    await tester.pumpAndSettle(const Duration(seconds: 3));

    Future<void> tapText(String label, {bool settle = true}) async {
      final f = find.text(label);
      expect(f, findsWidgets, reason: 'expected to find "$label"');
      await tester.tap(f.first, warnIfMissed: false);
      if (settle) await tester.pumpAndSettle(const Duration(seconds: 2));
    }

    /// Every visible string — how the result card is read back.
    List<String> visibleText() => [
          for (final e in find.byType(Text).evaluate())
            if ((e.widget as Text).data?.trim().isNotEmpty ?? false)
              (e.widget as Text).data!.trim(),
        ];

    Future<void> pumpSeconds(int n) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    /// Return to home by route. Tapping Back is unreliable here because where a
    /// finished registration leaves you is a product decision that may change,
    /// and the loop must not break when it does.
    Future<void> goHome() async {
      final scaffold = find.byType(Scaffold);
      if (scaffold.evaluate().isNotEmpty) {
        GoRouter.of(tester.element(scaffold.first)).go('/home');
      }
      await tester.pumpAndSettle(const Duration(seconds: 3));
    }

    final dogs = _onlyDog.isEmpty ? _dogs : [_onlyDog];

    // ---- split each dog's photos into enrol / held-out -------------------
    final enrol = <String, List<Uint8List>>{};
    final probe = <String, List<(String, Uint8List)>>{};
    for (final dog in dogs) {
      final files = Directory('$_root/$dog')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.jpg'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(files.length, greaterThan(_enrolCount),
          reason: '$dog needs a held-out photo as well as enrolment ones');
      enrol[dog] = [
        for (final f in files.take(_enrolCount))
          normalizeImage(f.readAsBytesSync()),
      ];
      // EVERY remaining photo — never registered, never uploaded, never
      // indexed. Scanning only one made the result hostage to which photo it
      // happened to be: the first run's single probes for two dogs were group
      // shots where the dog is distant, so the gate declined them and the run
      // reported 2/4 without ever testing whether matching works for those two.
      probe[dog] = [
        for (final f in files.skip(_enrolCount).take(_probeCap))
          (f.path.split('/').last, normalizeImage(f.readAsBytesSync())),
      ];
      debugPrint('LOOP: $dog enrol=${enrol[dog]!.length} probes=${probe[dog]!.length}');
    }

    // ---- register each dog through the wizard ----------------------------
    final registered = <String, String>{}; // folder -> dog name in the app
    for (final dog in dogs) {
      final name = 'TEST ${dog[0].toUpperCase()}${dog.substring(1)} $runId';
      if (_existingRunId.isNotEmpty) {
        registered[dog] = name;
        debugPrint('LOOP: reusing already-registered "$name"');
        continue;
      }
      debugPrint('LOOP: registering "$name"');

      queue
        ..clear()
        ..addAll(enrol[dog]!);

      await tapText('Add dog');
      for (var i = 0; i < _enrolCount; i++) {
        await tapText('Gallery');
      }
      await tapText('Next');
      await tapText('Skip nose print');
      await tapText('Skip for now');
      await tapText('Next');

      final nameField = find.byType(TextField).first;
      await tester.ensureVisible(nameField);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await tester.enterText(nameField, name);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await tapText('Next');

      await tapText('Register', settle: false);
      // Upload + batch commit + one index call per photo; a cold start makes
      // this genuinely slow, so pump rather than settle.
      await pumpSeconds(90);
      debugPrint('LOOP: after register "$name": ${visibleText().take(12)}');
      registered[dog] = name;
      await goHome();
    }

    // ---- scan each dog with photos it was never registered on ------------
    // outcome per probe: 'match' (named the right dog), 'wrong' (named another
    // dog — the only genuinely bad result), or 'declined' (the gate said no).
    final outcomes = <(String dog, String photo, String outcome, String saw)>[];
    for (final dog in dogs) {
      for (final (photoName, bytes) in probe[dog]!) {
        debugPrint('LOOP: scanning $dog / $photoName');
        queue
          ..clear()
          ..add(bytes);

        await tapText('Scan');
        // Two routes to the picker, depending on whether a camera exists. The
        // simulator has none, so the scan screen renders its "No camera here"
        // state and the gallery affordance is a different button — which is a
        // real product path (a denied camera permission looks the same), not
        // only a test-environment quirk.
        if (find.text('Choose from gallery instead').evaluate().isNotEmpty) {
          await tapText('Choose from gallery instead', settle: false);
        } else {
          await tapText('Choose a photo', settle: false);
        }
        await pumpSeconds(45);

        final saw = visibleText().join(' | ');
        final expected = registered[dog]!;
        // "Try again" is the gate's rejection card; a match card names a dog.
        final declined = saw.contains('Try again');
        final otherDog = registered.entries
            .where((e) => e.key != dog && saw.contains(e.value))
            .map((e) => e.value)
            .firstOrNull;
        final outcome = saw.contains(expected)
            ? 'match'
            : declined
                ? 'declined'
                : otherDog != null
                    ? 'wrong -> $otherDog'
                    : 'no-card';
        outcomes.add((dog, photoName, outcome, saw));
        debugPrint('LOOP RESULT $dog/$photoName => $outcome');
        if (outcome != 'match') {
          // Anything that is not a clean match needs its card text, or the run
          // reports a category without the evidence for it. `no-card` in
          // particular is ambiguous between BUG-016's "this phone doesn't have
          // their details yet" (correct behaviour) and the card genuinely
          // failing to render — and those want opposite responses.
          debugPrint('   CARD TEXT: $saw');
        }

        await goHome();
      }
    }

    // ---- report ----------------------------------------------------------
    debugPrint('\n================ REGISTER -> SCAN LOOP ================');
    for (final (dog, photo, outcome, _) in outcomes) {
      debugPrint('  ${outcome.padRight(22)} $dog / ${photo.length > 46 ? photo.substring(0, 46) : photo}');
    }
    final matched = outcomes.where((o) => o.$3 == 'match').length;
    final wrong = outcomes.where((o) => o.$3.startsWith('wrong')).length;
    final declined = outcomes.where((o) => o.$3 == 'declined').length;
    final answered = outcomes.length - declined;
    debugPrint('');
    debugPrint('  scans:            ${outcomes.length}');
    debugPrint('  gate declined:    $declined  (no identification attempted)');
    debugPrint('  answered:         $answered');
    debugPrint('  CORRECT:          $matched / $answered');
    debugPrint('  WRONG DOG NAMED:  $wrong   <- the only genuinely bad outcome');
    debugPrint('======================================================\n');

    // Asserting on the outcome would make an accuracy *measurement* into a
    // pass/fail gate, and this suite exists to report what actually happened.
    // The dump above is the deliverable; a wrong answer is a finding, not a
    // broken test.
    // A wrong identification is the one outcome that is never acceptable —
    // ADR-0020 lets the app show a hedged closest-dog card, but naming a
    // *different registered dog* with confidence is the failure this product
    // cannot have. Accuracy itself stays a measurement, not a gate.
    expect(wrong, 0, reason: 'a scan named the wrong registered dog');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
