// Store screenshots, captured from the REAL app against the LIVE dev project.
//
// !! MAC + SIMULATOR ONLY (ADR-0017) !! Needs live Firebase credentials and a
// booted iOS simulator. Run on a 6.9" device (iPhone 17 Pro Max) — that is the
// size App Store Connect asks for, and a screenshot at the wrong size is
// rejected at upload rather than at review.
//
//     flutter drive --driver=test_driver/integration_test.dart \
//       --target=integration_test/screenshots_test.dart \
//       -d D0C7ADD9-16A4-4BA0-BB4C-5A88828912FE \
//       --dart-define=ENV=dev \
//       --dart-define=TEST_PASSWORD="$SNOUTBOOK_TEST_PASSWORD" \
//       --dart-define=AI_BASE_URL=https://pawid-ai-dev-176910634345.asia-south1.run.app
//
// These are marketing assets, so they show real screens with real data from the
// dev project — never mockups. Anything that would be dishonest in a listing
// (a match card with an invented confidence) is not staged here; the scan
// result shot has to come from a real scan.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';

import 'package:pawid/firebase_options.dart';
import 'package:pawid/main.dart' as app;

const _email = 'pawid-tester@example.com';
/// Never written in the repo: pass --dart-define=TEST_PASSWORD=...
const _password = String.fromEnvironment('TEST_PASSWORD');

/// A dog that exists in the dev project, for the profile shot.
const _dogId = 'OeaVR38CuvPA4Y0MIeEC';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    if (_password.isEmpty) fail('pass --dart-define=TEST_PASSWORD=...');
    await FirebaseAuth.instance.signOut();
    await FirebaseAuth.instance
        .signInWithEmailAndPassword(email: _email, password: _password);
    debugPrint('SHOT: signed in as ${FirebaseAuth.instance.currentUser?.displayName}');
  });

  testWidgets('capture store screenshots', (tester) async {
    // iOS renders through a platform view; without this the screenshot comes
    // back blank.
    await binding.convertFlutterSurfaceToImage();

    // `app.main()` returns once runApp is scheduled; the pump below is what
    // actually waits for the first frame.
    unawaited(Future<void>.sync(app.main));
    await tester.pumpAndSettle(const Duration(seconds: 3));

    Future<void> shot(String name) async {
      await tester.pumpAndSettle(const Duration(milliseconds: 600));
      await binding.takeScreenshot(name);
    }

    await shot('01-home');

    // Navigate by route rather than by tapping: the shots are of *screens*,
    // and a tap path that changes breaks the capture for no good reason.
    void go(String location) {
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
    }

    // --- a dog's profile: the "this dog has a name" moment ---------------
    go('/dog/$_dogId');
    await tester.pumpAndSettle(const Duration(seconds: 3));
    await shot('02-dog-profile');
    // Scroll to the DOs & DON'Ts knowledge card with its sources.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await shot('03-dog-knowledge');

    // --- registration wizard ---------------------------------------------
    go('/register');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await shot('04-register');

    // --- scan entry -------------------------------------------------------
    go('/scan');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await shot('05-scan');

    // --- you: the board (round 8) ------------------------------------------
    go('/you');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await shot('06-you');

    // --- settings + the deletion flow both stores require -----------------
    go('/settings');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await shot('07-settings');

    go('/settings/delete-account');
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await shot('08-delete-account');
  });
}
