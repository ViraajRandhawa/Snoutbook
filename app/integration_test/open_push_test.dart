// A notification must not stop the app while it starts. Runs on an iPhone
// simulator (.github/workflows/ios-links.yml), which sends one every second:
// what it tests is native.
//
// Until our own code listens (ApnsPlugin's `start`), iOS hands a notification
// to the plugins. Release builds never start Firebase, but its sign-in plugin
// is still linked and asked for it: "The default FirebaseApp instance must be
// configured", and the app was gone.
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('notifications while the app starts, without Firebase',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('starting')));
    expect(Firebase.apps, isEmpty, reason: 'as in a release build');
    // Nobody calls `start` here, so this is the first moment, held for longer.
    await Future<void>.delayed(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('starting'), findsOneWidget);
  });
}
