// A sign-in link must not stop the app. Runs on an iPhone simulator
// (.github/workflows/ios-links.yml): what it tests is native.
//
// Release builds never start Firebase, but its sign-in plugin is still linked,
// and every link the app is opened with used to reach it: "The default
// FirebaseApp instance must be configured", and the app was gone.
import 'package:app_links/app_links.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a sign-in link reaches the open app, without Firebase',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('open')));
    expect(Firebase.apps, isEmpty, reason: 'as in a release build');

    final link = Uri.parse('com.snoutbook.app://login-callback?test=1');
    final received = AppLinks().uriLinkStream.firstWhere((u) => u == link);
    expect(await launchUrl(link, mode: LaunchMode.externalApplication), isTrue);
    expect(await received.timeout(const Duration(seconds: 20)), link);

    // The other plugins get the link after app_links has sent it on.
    await Future<void>.delayed(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('open'), findsOneWidget);
  });
}
