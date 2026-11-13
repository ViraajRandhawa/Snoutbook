// Firebase configuration for the **prod** project (`pawid-app-prod2`).
//
// Shape-identical to the FlutterFire-CLI-generated `firebase_options.dart`
// (dev), because `app_env.dart` picks between the two by `AppEnv` and they must
// be interchangeable. Written by hand on 2026-08-01 from `firebase apps:sdkconfig`
// rather than by `flutterfire configure`: the CLI was not installed on this Mac
// and the three prod apps (iOS/Android/Web) were already registered, so there
// was nothing for it to create — only values to copy.
//
// Regenerating is safe and preferred once the CLI is present:
//
//   dart pub global activate flutterfire_cli
//   flutterfire configure --project=pawid-app-prod2 \
//     --out=lib/firebase_options_prod.dart --ios-bundle-id=com.snoutbook.app
//
// These are client API keys. They are public by design — a Firebase web/mobile
// API key identifies the project, it does not authorize anything. Access is
// decided by `firestore.rules` and `storage.rules`, which is why those are the
// audited artefacts and this file is not a secret.
//
// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Prod [FirebaseOptions], selected by [EnvConfig] when `--dart-define=ENV=prod`.
class ProdFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'Snoutbook prod is configured for iOS, Android and web only — '
          '$defaultTargetPlatform has no registered Firebase app.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAsravQ6o4VqLtfEmp_Sh5kAHxjfMOD56U',
    appId: '1:91690328901:web:8d5e825d9e1ec4fbc4d42c',
    messagingSenderId: '91690328901',
    projectId: 'pawid-app-prod2',
    authDomain: 'pawid-app-prod2.firebaseapp.com',
    storageBucket: 'pawid-app-prod2.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCCLe7ZbEQ-cxsT5ROM-hxSr42lPXKSMKg',
    appId: '1:91690328901:android:df04f5886c60fbb5c4d42c',
    messagingSenderId: '91690328901',
    projectId: 'pawid-app-prod2',
    storageBucket: 'pawid-app-prod2.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyD6HQML3_OWjZOXrYZPPL2yvpHZisklTzo',
    appId: '1:91690328901:ios:e8434abbe97757c6c4d42c',
    messagingSenderId: '91690328901',
    projectId: 'pawid-app-prod2',
    storageBucket: 'pawid-app-prod2.firebasestorage.app',
    iosClientId: '91690328901-4o6cq3j1hkl03jmp5cpd9nl1j9aoa0nt.apps.googleusercontent.com',
    iosBundleId: 'com.snoutbook.app',
  );
}
