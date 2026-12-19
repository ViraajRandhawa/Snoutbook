import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/features/auth/application/email_link_handler.dart';
import 'package:pawid/features/auth/presentation/email_link_error_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

void main() {
  test('parses token_hash and type from fragment and query', () {
    final frag = parseEmailAuthLink(
      Uri.parse('com.snoutbook.app://login-callback#token_hash=abc&type=signup'),
    );
    expect(frag, (tokenHash: 'abc', type: sb.OtpType.signup));

    final query = parseEmailAuthLink(
      Uri.parse('com.snoutbook.app://login-callback?token_hash=xyz&type=magiclink'),
    );
    expect(query, (tokenHash: 'xyz', type: sb.OtpType.magiclink));

    final email = parseEmailAuthLink(
      Uri.parse('com.snoutbook.app://login-callback#token_hash=e1&type=email'),
    );
    expect(email, (tokenHash: 'e1', type: sb.OtpType.email));
  });

  test('ignores unrelated URIs, missing token_hash, or unknown type', () {
    expect(parseEmailAuthLink(Uri.parse('https://example.com/#token_hash=a&type=signup')), isNull);
    expect(parseEmailAuthLink(Uri.parse('com.snoutbook.app://other#token_hash=a&type=signup')), isNull);
    expect(parseEmailAuthLink(Uri.parse('com.snoutbook.app://login-callback#type=signup')), isNull);
    expect(parseEmailAuthLink(Uri.parse('com.snoutbook.app://login-callback#token_hash=a&type=recovery')), isNull);
  });

  test('handleEmailAuthUri calls onSuccess on valid verify and onExpired on error', () async {
    var ok = 0;
    var expired = 0;
    final uri = Uri.parse('com.snoutbook.app://login-callback#token_hash=tok&type=magiclink');

    expect(
      await handleEmailAuthUri(
        uri,
        verify: (hash, type) async {
          expect(hash, 'tok');
          expect(type, sb.OtpType.magiclink);
        },
        onSuccess: () => ok++,
        onExpired: () => expired++,
      ),
      isTrue,
    );
    expect((ok, expired), (1, 0));

    expect(
      await handleEmailAuthUri(
        uri,
        verify: (_, _) async => throw const sb.AuthException('expired'),
        onSuccess: () => ok++,
        onExpired: () => expired++,
      ),
      isFalse,
    );
    expect((ok, expired), (1, 1));
  });

  testWidgets('EmailLinkErrorScreen shows expired message and Send a new link button',
      (tester) async {
    final router = GoRouter(
      initialLocation: '/email-link-error',
      routes: [
        GoRoute(path: '/email-link-error', builder: (_, _) => const EmailLinkErrorScreen()),
        GoRoute(path: '/signup', builder: (_, _) => const Scaffold(body: Text('signup'))),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      theme: buildLightTheme(),
      routerConfig: router,
    ));
    await tester.pumpAndSettle();

    expect(find.text('This link has expired'), findsOneWidget);
    await tester.tap(find.byKey(const Key('email-link-resend')));
    await tester.pumpAndSettle();
    expect(find.text('signup'), findsOneWidget);
  });

  test('handles OAuth browser-fallback code and error callbacks', () async {
    final seen = <Uri>[];
    var ok = 0;
    var expired = 0;
    final codeUri = Uri.parse('com.snoutbook.app://login-callback?code=abc123');
    final errUri = Uri.parse(
      'com.snoutbook.app://login-callback?error=access_denied&error_description=cancelled',
    );

    expect(isOAuthCallbackLink(codeUri), isTrue);
    expect(isOAuthCallbackLink(errUri), isTrue);
    expect(
      isOAuthCallbackLink(Uri.parse('com.snoutbook.app://login-callback')),
      isFalse,
    );

    expect(
      await handleEmailAuthUri(
        codeUri,
        verify: (_, _) async => fail('must not call verifyOTP for OAuth code'),
        onOAuth: (u) async => seen.add(u),
        onSuccess: () => ok++,
        onExpired: () => expired++,
      ),
      isTrue,
    );
    expect(seen, [codeUri]);
    expect((ok, expired), (1, 0));

    expect(
      await handleEmailAuthUri(
        errUri,
        verify: (_, _) async => fail('must not call verifyOTP for error'),
        onOAuth: (u) async => fail('must not call getSessionFromUrl for error'),
        onSuccess: () => ok++,
        onExpired: () => expired++,
      ),
      isFalse,
    );
    expect((ok, expired), (1, 1));
  });
}
