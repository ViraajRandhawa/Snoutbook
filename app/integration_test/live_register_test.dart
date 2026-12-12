// LIVE registration wizard drive — bug-hunt session 2026-07-27.
// Writes a clearly-named test dog to the LIVE dev project. Cleaned up afterwards.
//
// !! MAC + LIVE-PROJECT ONLY — THIS WILL NOT RUN ON THE WINDOWS BOX !!
// Needs an iOS simulator (ADR-0017), live Firebase credentials, and fixture
// photos at a hardcoded macOS scratchpad path that no longer exists after the
// session. A bug-hunting instrument, not F-011-T9's deliverable (see TD-005).
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:integration_test/integration_test.dart';

import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/auth/firebase_auth_repository.dart';
import 'package:pawid/data/users/age_confirmation_repository.dart';
import 'package:pawid/firebase_options.dart';
import 'package:pawid/main.dart';

const _dir =
    '/private/tmp/claude-501/-Users-navneetrandhawa-PawID/9700e43f-153f-43e4-925b-4c61f85d3423/scratchpad';

const _testDogName = 'BUGHUNT Test Dog';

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
    debugPrint('REG: signed in as ${FirebaseAuth.instance.currentUser?.uid}');
  });

  void dump(String tag) {
    final texts = <String>[];
    for (final e in find.byType(Text).evaluate()) {
      final t = (e.widget as Text).data;
      if (t != null && t.trim().isNotEmpty) texts.add(t.trim());
    }
    debugPrint('REG[$tag]: ${texts.join(" | ")}');
  }

  testWidgets('LIVE: full registration wizard', (tester) async {
    final photo = normalizeImage(
        await File('$_dir/wiki_Beagle_Far.jpg').readAsBytes());
    debugPrint('REG: fixture normalized to ${photo.length} bytes');

    final container = ProviderContainer(overrides: [
      authRepositoryProvider
          .overrideWithValue(FirebaseAuthRepository(FirebaseAuth.instance)),
      ageConfirmationRepositoryProvider
          .overrideWithValue(const PreconfirmedAgeConfirmationRepository()),
      imageCaptureProvider
          .overrideWithValue((ImageSource _) async => photo),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const PawIdApp()),
    );
    await tester.pumpAndSettle(const Duration(seconds: 3));
    dump('home');

    Future<void> tapText(String label, {bool settle = true}) async {
      final f = find.text(label);
      expect(f, findsWidgets, reason: 'expected to find "$label"');
      await tester.tap(f.first, warnIfMissed: false);
      if (settle) await tester.pumpAndSettle(const Duration(seconds: 2));
    }

    await tapText('Add dog');
    dump('step-photos');

    // Add two body photos through the injected capture provider.
    await tapText('Gallery');
    await tapText('Gallery');
    dump('step-photos-after-add');

    await tapText('Next');
    dump('step-nose');

    await tapText('Skip nose print');
    // Skipping opens a confirmation dialog before it takes effect.
    await tapText('Skip for now');
    dump('step-nose-after-skip');
    await tapText('Next');
    dump('step-details');

    // Name field — scroll it into view first.
    final nameField = find.byType(TextField).first;
    await tester.ensureVisible(nameField);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.enterText(nameField, _testDogName);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tapText('Next');
    dump('step-confirm');

    await tapText('Register', settle: false);
    // Registration = upload + batch commit + per-photo index calls (cold start
    // can take a while); pump generously rather than settling.
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    dump('after-submit');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
