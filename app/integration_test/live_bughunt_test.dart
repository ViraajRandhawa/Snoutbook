// LIVE end-to-end probes — bug-hunt session 2026-07-27 (devlog 002).
//
// Runs the REAL app code against LIVE Firebase (pawid-app-dev2) and the LIVE
// deployed AI service. Temporary; delete when the session's findings are fixed.
//
// !! MAC + LIVE-PROJECT ONLY — THIS WILL NOT RUN ON THE WINDOWS BOX !!
// It needs an iOS simulator (ADR-0017), live Firebase credentials, and the
// fixture photos below, whose paths are hardcoded to a macOS scratchpad that no
// longer exists after the session. To reuse: point `_fixtureDir` at any folder
// holding `dogs/*.jpg` (a registered dog), `others/*.jpg` (unregistered dogs)
// and `nondog.jpg`. This is a bug-hunting instrument, NOT F-011-T9's deliverable
// — see TD-005, which this does not repay.
//
// Run with:
//   flutter test integration_test/live_bughunt_test.dart \
//     -d <simulator-udid> \
//     --dart-define=AI_BASE_URL=https://pawid-ai-dev-roe5bj4kia-el.a.run.app
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:integration_test/integration_test.dart';

import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/auth/firebase_auth_repository.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/data/scan/scan_result.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/firebase_options.dart';
import 'package:pawid/main.dart';

const _fixtureDir =
    '/private/tmp/claude-501/-Users-navneetrandhawa-PawID/9700e43f-153f-43e4-925b-4c61f85d3423/scratchpad';

Future<Uint8List> _fixture(String relative) async =>
    File('$_fixtureDir/$relative').readAsBytes();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    if (FirebaseAuth.instance.currentUser == null) {
      // No guests (ADR-0050): a confirmed test account, given at run time.
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: const String.fromEnvironment('TEST_EMAIL'),
        password: const String.fromEnvironment('TEST_PASSWORD'),
      );
    }
  });

  ProviderContainer container({Uint8List? captureBytes}) {
    return ProviderContainer(
      overrides: [
        authRepositoryProvider
            .overrideWithValue(FirebaseAuthRepository(FirebaseAuth.instance)),
        ageConfirmationRepositoryProvider
            .overrideWithValue(const PreconfirmedAgeConfirmationRepository()),
        if (captureBytes != null)
          imageCaptureProvider.overrideWithValue(
            (ImageSource _) async => captureBytes,
          ),
      ],
    );
  }

  // ---- A. Live scan: a REGISTERED dog should come back as a confident match.
  testWidgets('LIVE scan of a registered dog', (tester) async {
    final ref = container();
    addTearDown(ref.dispose);

    final photo = normalizeImage(await _fixture('dogs/SrS0d7WWYjaLmwXIhbHz.jpg'));
    final dogs = await ref.read(dogRepositoryProvider).watchDogs().first;
    debugPrint('LIVE-A: local gallery has ${dogs.length} dog(s)');

    final result = await ref
        .read(aiClientProvider)
        .identify(photo: photo, candidates: dogs);

    debugPrint('LIVE-A: outcome=${result.outcome} band=${result.band} '
        'score=${result.score} dog=${result.matchedDog?.name} '
        'nearby=${result.nearby}');
    expect(result.outcome, ScanOutcome.match);
  }, timeout: const Timeout(Duration(minutes: 5)));

  // ---- B. Live scan: an UNREGISTERED dog must produce ADR-0020's `weak` card,
  //         not a dead end and not a confident match.
  testWidgets('LIVE scan of an unregistered dog', (tester) async {
    final ref = container();
    addTearDown(ref.dispose);

    final dogs = await ref.read(dogRepositoryProvider).watchDogs().first;
    for (final name in ['other1.jpg', 'other2.jpg']) {
      final photo = normalizeImage(await _fixture('others/$name'));
      final result = await ref
          .read(aiClientProvider)
          .identify(photo: photo, candidates: dogs);
      debugPrint('LIVE-B[$name]: outcome=${result.outcome} band=${result.band} '
          'score=${result.score} dog=${result.matchedDog?.name}');
      expect(result.outcome, ScanOutcome.weak);
      expect(result.matchedDog, isNotNull);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  // ---- C. Quality gate: a photo with no dog in it must be a typed rejection.
  testWidgets('LIVE scan of a non-dog image', (tester) async {
    final ref = container();
    addTearDown(ref.dispose);

    final photo = normalizeImage(await _fixture('nondog.jpg'));
    final result =
        await ref.read(aiClientProvider).identify(photo: photo, candidates: const []);
    debugPrint('LIVE-C: outcome=${result.outcome} reason=${result.rejectionReason}');
    expect(result.outcome, ScanOutcome.rejected);
  }, timeout: const Timeout(Duration(minutes: 5)));

  // ---- D. The app's own UI, driven for real: full registration wizard.
  testWidgets('LIVE register wizard end-to-end', (tester) async {
    final photo = normalizeImage(await _fixture('dogs/rRHHFe0TKsfvfx0ePgPY.jpg'));
    final ref = container(captureBytes: photo);
    addTearDown(ref.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: ref, child: const PawIdApp()),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));
    debugPrint('LIVE-D: landed on ${find.byType(Scaffold).evaluate().length} scaffold(s)');

    // Walk to the register screen.
    final registerCta = find.text('Add dog');
    if (registerCta.evaluate().isEmpty) {
      debugPrint('LIVE-D: no "Add dog" menu item found — dumping visible text');
      for (final w in find.byType(Text).evaluate()) {
        final t = (w.widget as Text).data;
        if (t != null && t.trim().isNotEmpty) debugPrint('   • $t');
      }
      fail('could not find the register entry point');
    }
    await tester.tap(registerCta.first);
    await tester.pumpAndSettle(const Duration(seconds: 2));

    debugPrint('LIVE-D: on register screen');
    for (final w in find.byType(Text).evaluate()) {
      final t = (w.widget as Text).data;
      if (t != null && t.trim().isNotEmpty) debugPrint('   • $t');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
