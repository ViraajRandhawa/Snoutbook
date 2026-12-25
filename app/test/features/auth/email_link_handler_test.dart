import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' show ClientException;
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
        GoRoute(
            path: '/signup',
            builder: (_, _) =>
                Scaffold(appBar: AppBar(), body: const Text('signup'))),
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
    // Somebody who has an account after all can go back and sign in (sb47).
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('email-link-sign-in')), findsOneWidget);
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

  test('a verified sign-up link asks for the password before it signs in; a '
      'sign-in link does not (sb43)', () async {
    // Supabase keeps the password of the first sign-up with an address, which
    // may be somebody else's.
    Future<List<String>> open(String type) async {
      final log = <String>[];
      await handleEmailAuthUri(
        Uri.parse('com.snoutbook.app://login-callback#token_hash=t&type=$type'),
        verify: (_, _) async => log.add('verify'),
        onSignUp: () async => log.add('password'),
        onSuccess: () => log.add('in'),
        onExpired: () => log.add('expired'),
      );
      return log;
    }

    expect(await open('signup'), ['verify', 'password', 'in']);
    expect(await open('magiclink'), ['verify', 'in']);
  });

  test('a link that worked is never called expired, whatever fails after it '
      '(sb43)', () async {
    var signedIn = false;
    await handleEmailAuthUri(
      Uri.parse('com.snoutbook.app://login-callback#token_hash=t&type=signup'),
      verify: (_, _) async {},
      onSignUp: () async => throw Exception('storage full'),
      onSuccess: () => signedIn = true,
      onExpired: () => fail('the link worked'),
    );
    expect(signedIn, isTrue);
  });

  test('a refused sign-up link never asks for a password', () async {
    var asked = false;
    await handleEmailAuthUri(
      Uri.parse('com.snoutbook.app://login-callback#token_hash=t&type=signup'),
      verify: (_, _) async => throw const sb.AuthException('expired'),
      onSignUp: () async => asked = true,
      onSuccess: () => fail('not signed in'),
      onExpired: () {},
    );
    expect(asked, isFalse);
  });

  test('a link opened without a connection is not called expired (sb43)', () async {
    for (final error in <Object>[
      ClientException('no route'),
      sb.AuthRetryableFetchException(),
    ]) {
      final log = <String>[];
      await handleEmailAuthUri(
        Uri.parse('com.snoutbook.app://login-callback#token_hash=t&type=signup'),
        verify: (_, _) async => throw error,
        onSuccess: () => log.add('in'),
        onExpired: () => log.add('expired'),
        onOffline: () => log.add('offline'),
      );
      expect(log, ['offline'], reason: '$error');
    }
  });

  testWidgets('the link error screens lead back to sign in (sb43)', (tester) async {
    for (final at in ['/email-link-error', '/email-link-error?offline=1']) {
      final router = GoRouter(
        initialLocation: at,
        routes: [
          GoRoute(
              path: '/email-link-error',
              builder: (_, s) => EmailLinkErrorScreen(
                  offline: s.uri.queryParameters['offline'] == '1')),
          GoRoute(path: '/signin', builder: (_, _) => const Scaffold(body: Text('signin'))),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(
        key: ValueKey(at),
        theme: buildLightTheme(),
        routerConfig: router,
      ));
      await tester.pumpAndSettle();
      expect(find.text('This link has expired'),
          at.contains('offline') ? findsNothing : findsOneWidget);
      await tester.tap(find.byKey(const Key('email-link-sign-in')));
      await tester.pumpAndSettle();
      expect(find.text('signin'), findsOneWidget);
    }
  });
}
