import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// The published privacy policy. Apple guideline 5.1.1(i) wants it linked
/// inside the app, not only in the store listing. Source of the page:
/// site/privacy.html (snoutbook.in, Vercel).
final kPrivacyPolicyUrl = Uri.parse('https://snoutbook.in/privacy');

/// The terms of use and community rules (site/terms.html).
final kTermsUrl = Uri.parse('https://snoutbook.in/terms');

/// The Grievance Officer's inbox (IT Rules 2021, rule 3(2)(a)). The same
/// address is in the privacy policy, the terms and the support page.
const kGrievanceEmail = 'grievance@snoutbook.in';

/// A mail to the Grievance Officer with the subject the policy asks for.
final kGrievanceMailUri = Uri(
  scheme: 'mailto',
  path: kGrievanceEmail,
  query: 'subject=Grievance',
);

/// Help with the app (the You page's last row; site/support.html).
const kSupportEmail = 'support@snoutbook.in';

final kSupportMailUri = Uri(scheme: 'mailto', path: kSupportEmail);

/// Opens a link and reports whether it opened. Overridden in tests.
typedef LinkOpener = Future<bool> Function(Uri uri);

final linkOpenerProvider = Provider<LinkOpener>((ref) => _launch);

Future<bool> _launch(Uri uri) => launchUrl(
      uri,
      // Web pages open in the in-app browser, so the person stays in
      // Snoutbook; mail goes to their mail app.
      mode: uri.scheme == 'mailto'
          ? LaunchMode.externalApplication
          : LaunchMode.inAppBrowserView,
    );

/// Opens [uri]. If nothing can open it (no mail app, no browser), shows
/// [fallback] instead, so the address is never lost.
Future<void> openLink(
  BuildContext context,
  WidgetRef ref,
  Uri uri, {
  required String fallback,
}) async {
  var opened = false;
  try {
    opened = await ref.read(linkOpenerProvider)(uri);
  } catch (e) {
    debugPrint('could not open $uri: $e');
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(fallback)));
  }
}
