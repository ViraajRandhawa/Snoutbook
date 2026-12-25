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

/// Every form a link to the app can have. The website (site/account-link.js)
/// makes the first two and finishes a reset and a new address by itself; those
/// two are here because the server may send them to the app's address as well.
const _links = {
  'sign-up': '#token_hash=test&type=signup',
  'sign-in by email': '#token_hash=test&type=magiclink',
  'password reset': '#token_hash=test&type=recovery',
  'change of email': '#token_hash=test&type=email_change',
  'Google in the browser': '?code=test',
  'an error': '?error=access_denied&error_description=test',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final MapEntry(key: name, value: rest) in _links.entries) {
    testWidgets('$name: the link reaches the open app, without Firebase',
        (tester) async {
      await tester.pumpWidget(MaterialApp(home: Text(name)));
      expect(Firebase.apps, isEmpty, reason: 'as in a release build');

      final link = Uri.parse('com.snoutbook.app://login-callback$rest');
      final received = AppLinks().uriLinkStream.firstWhere((u) => u == link);
      expect(
          await launchUrl(link, mode: LaunchMode.externalApplication), isTrue);
      expect(await received.timeout(const Duration(seconds: 20)), link);

      // The other plugins get the link after app_links has sent it on.
      await Future<void>.delayed(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text(name), findsOneWidget);
    });
  }
}
