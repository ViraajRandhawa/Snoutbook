import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// The published privacy policy. Apple guideline 5.1.1(i) wants it linked
/// inside the app, not only in the store listing. Source of the page:
/// docs/06-operations/store-submission/site/privacy.html.
final kPrivacyPolicyUrl =
    Uri.parse('https://viraajrandhawa.github.io/pawid-site/privacy.html');

/// The terms of use and community rules (site/terms.html).
final kTermsUrl =
    Uri.parse('https://viraajrandhawa.github.io/pawid-site/terms.html');

/// The Grievance Officer's inbox (IT Rules 2021, rule 3(2)(a)).
///
/// PLACEHOLDER: the owner is creating a dedicated inbox (ruling of
/// 2026-11-16, launch-compliance row 17). The same token is in the privacy
/// policy, the terms and the site pages. When the address exists, replace
/// every copy in one commit: `git grep -l grievance.tbd@snoutbook.invalid`.
const kGrievanceEmail = 'grievance.tbd@snoutbook.invalid';

/// A mail to the Grievance Officer with the subject the policy asks for.
final kGrievanceMailUri = Uri(
  scheme: 'mailto',
  path: kGrievanceEmail,
  query: 'subject=Grievance',
);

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
