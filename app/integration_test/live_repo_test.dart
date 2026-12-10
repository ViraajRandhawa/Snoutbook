// LIVE repository-level registration — bug-hunt session 2026-07-27.
// Distinguishes "the wizard hangs" from "the integration-test pump() doesn't
// drive real network I/O" by awaiting registerDog() directly.
//
// !! MAC + LIVE-PROJECT ONLY — THIS WILL NOT RUN ON THE WINDOWS BOX !!
// Needs an iOS simulator (ADR-0017), live Firebase credentials, and fixture
// photos at a hardcoded macOS scratchpad path that no longer exists after the
// session. A bug-hunting instrument, not F-011-T9's deliverable (see TD-005).
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:pawid/core/images/image_pipeline.dart';
import 'package:pawid/data/auth/auth_repository.dart';
import 'package:pawid/data/auth/firebase_auth_repository.dart';
import 'package:pawid/data/dogs/dog_repository.dart';
import 'package:pawid/firebase_options.dart';

const _dir =
    '/private/tmp/claude-501/-Users-navneetrandhawa-PawID/9700e43f-153f-43e4-925b-4c61f85d3423/scratchpad';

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

  testWidgets('LIVE: registerDog end-to-end, timed', (tester) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    debugPrint('REPO: uid=$uid');

    final container = ProviderContainer(overrides: [
      authRepositoryProvider
          .overrideWithValue(FirebaseAuthRepository(FirebaseAuth.instance)),
    ]);
    addTearDown(container.dispose);

    // Two body photos, exactly as the wizard would hold them.
    final photos = <Uint8List>[
      normalizeImage(await File('$_dir/wiki_Beagle_Far.jpg').readAsBytes()),
      normalizeImage(await File('$_dir/wiki_Golden_Ret.jpg').readAsBytes()),
    ];
    debugPrint('REPO: photo sizes = ${photos.map((p) => p.length).toList()}');

    final draft = DogDraft(
      details: const DogDetails(
        name: 'BUGHUNT Test Dog',
        sex: 'unknown',
        ageBand: 'adult',
        temperamentTags: ['friendly'],
        areaLabel: 'bughunt-scratch',
      ),
      bodyPhotos: photos,
      geohash: 'tdr1t',
    );

    final sw = Stopwatch()..start();
    String? id;
    Object? failure;
    try {
      id = await container
          .read(dogRepositoryProvider)
          .registerDog(draft, registeredBy: uid);
    } catch (e, st) {
      failure = e;
      debugPrint('REPO: registerDog THREW: $e\n$st');
    }
    sw.stop();
    debugPrint('REPO: registerDog took ${sw.elapsedMilliseconds} ms -> id=$id');
    expect(failure, isNull, reason: 'registerDog threw');
    expect(id, isNotNull);
    debugPrint('REPO: CREATED_DOG_ID=$id');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
