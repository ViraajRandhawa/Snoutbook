import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/users/age_confirmation_repository.dart';
import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/application/claim_gate.dart';
import '../../features/auth/application/email_otp_signup.dart';
import '../../features/auth/presentation/email_link_error_screen.dart';
import '../../features/auth/presentation/set_password_screen.dart';
import '../../features/auth/presentation/age_gate_screen.dart';
import '../../features/auth/presentation/create_account_screen.dart';
import '../../features/auth/presentation/finishing_setup_screen.dart';
import '../../features/auth/presentation/sign_in_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/board/presentation/you_screen.dart';
import '../../features/confirmations/presentation/sightings_review.dart';
import '../../features/dog_profile/presentation/dog_profile_screen.dart';
import '../../features/map/presentation/map_screen.dart';
import '../../features/near_you/presentation/near_you_screen.dart';
import '../../features/my_dogs/presentation/my_dogs_screen.dart';
import '../../features/notifications/application/push_service.dart';
import '../../features/notifications/presentation/push_settings.dart';
import '../../features/register/presentation/register_screen.dart';
import '../../features/scan/presentation/scan_screen.dart';
import '../../features/settings/presentation/about_page.dart';
import '../../features/settings/presentation/delete_account_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/shell/presentation/main_shell.dart';
import '../widgets/notebook/notebook_paper.dart';
import '../../features/auth/application/signed_out.dart';
import '../../features/welcome/application/intro_seen.dart';
import '../../features/welcome/presentation/welcome_screen.dart';

/// Whether the signed-in person has confirmed their age; null signed out.
final _routerAgeProvider = Provider<AsyncValue<bool>?>((ref) {
  // Keyed by uid, so one account's answer is never shown to the next.
  final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
  // Not before the old account has moved over: its answer comes with it.
  if (uid == null || ref.watch(claimGateProvider) != ClaimGate.settled) {
    return null;
  }
  return ref.watch(ageConfirmedProvider(uid));
});

/// Pages that are about the person's own account or write something.
/// Where a tapped notification waits instead of opening its dog.
const _outsideApp = {
  '/',
  '/welcome',
  '/signin',
  '/signup',
  '/email-link-error',
  '/finishing',
  '/set-password',
  '/confirm-age',
};

/// The tabs' own pages: a link to one switches to that tab. Pushed, it would sit
/// on top of the tab the person was on, and with a page open it crashes.
const _tabPages = {'/scan', '/map', '/my-dogs', '/you'};

bool _needsAccount(String location) =>
    location == '/register' ||
    location == '/settings/delete-account' ||
    location == '/settings/review';

/// The app router. Auth-gating lives here as a single redirect on auth state —
/// no per-screen checks (frontend.md navigation). One router for the app's
/// life, re-run when sign-in state changes, so signing in from the account
/// sheet leaves the person where they were (ADR-0051).
///
/// Shape (camera-first shell, 2026-11-14): a signed-in person lands on the
/// scanner, somebody without an account on the map. The four main tabs share
/// one bottom menu ([MainShell]); each tab keeps its place. Sign-in and
/// full-screen pages sit on the root navigator and cover the menu.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  // Full-screen routes are parented here so they cover the shell and its menu.
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  final browsing = ref.watch(signedOutBrowsingProvider);
  late final GoRouter router;
  var signedIn = ref.read(authControllerProvider).value != null;
  ref.listen(authControllerProvider, (previous, next) {
    if (next.isLoading) return;
    final now = next.value != null;
    // A failed attempt changes nobody: the screens tell it themselves, and
    // re-running the router then puts back a page that is closing.
    if (!now && !signedIn && !(previous?.isLoading ?? true)) return;
    // Signing out always ends on the sign-in screen (the account sheet's own
    // "Sign out" stays in the sheet).
    if (signedIn && !now && !ref.read(signingInPlaceProvider)) {
      router.go('/signin');
    }
    signedIn = now;
    refresh.value++;
  });
  ref.listen(_routerAgeProvider, (_, _) => refresh.value++);
  ref.listen(claimGateProvider, (_, _) => refresh.value++);
  ref.listen(signingInPlaceProvider, (_, _) => refresh.value++);
  ref.listen(pendingPasswordProvider, (_, _) => refresh.value++);

  router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: refresh,
    // A link the router has no page for (a sign-in callback such as
    // com.snoutbook.app://login-callback?code=..., anything else that opens
    // the app) starts over at the gate instead of failing (sb31).
    onException: (context, state, router) => router.go('/'),
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      // While auth is resolving, hold wherever we are (the splash gate).
      if (auth.isLoading) return null;
      // The account sheet looks after itself.
      if (ref.read(signingInPlaceProvider)) return null;
      final at = state.matchedLocation;
      // The two screens about getting an account (S-02, S-03).
      final atAuthScreen =
          at == '/signin' || at == '/signup' || at == '/email-link-error';
      if (auth.value == null) {
        // An auth *error* must be seen where it can be explained and retried,
        // never behind the splash spinner (TD-BETA-AUTH).
        if (auth.hasError && (at == '/' || !browsing)) {
          return at == '/signin' ? null : '/signin';
        }
        // The first-run intro, once per install, at a signed-out launch (sb40).
        final intro = !ref.read(introSeenProvider);
        if (at == '/' && intro) return '/welcome';
        if (at == '/welcome') return intro ? null : '/';
        if (!browsing) return atAuthScreen ? null : '/signin';
        if (at == '/' ||
            at == '/finishing' ||
            at == '/confirm-age' ||
            at == '/set-password' ||
            at == '/home') {
          return '/map';
        }
        return _needsAccount(at) ? '/signin' : null;
      }
      // The old app's account moves over before anything can write (M30).
      if (ref.read(claimGateProvider) != ClaimGate.settled) {
        return at == '/finishing' ? null : '/finishing';
      }
      // An email OTP sign-up link just opened the app: set password first (T11).
      if (ref.read(pendingPasswordProvider)) {
        return at == '/set-password' ? null : '/set-password';
      }
      // Snoutbook is 18+ (launch-compliance row 21): every account confirms
      // once before anything else. Until we know, hold on the splash.
      final age = ref.read(_routerAgeProvider);
      if (age == null || !age.hasValue) return at == '/' ? null : '/';
      if (age.value != true) {
        return at == '/confirm-age' ? null : '/confirm-age';
      }
      if (atAuthScreen ||
          at == '/' ||
          at == '/finishing' ||
          at == '/confirm-age' ||
          at == '/welcome' ||
          at == '/home') {
        // The scanner is the first screen, at launch and after sign-in.
        return '/scan';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/signin', builder: (context, state) => const SignInScreen()),
      GoRoute(
          path: '/welcome', builder: (context, state) => const WelcomeScreen()),
      GoRoute(
        path: '/signup',
        builder: (context, state) => const CreateAccountScreen(),
      ),
      GoRoute(
        path: '/set-password',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SetPasswordScreen(),
      ),
      GoRoute(
        path: '/email-link-error',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => EmailLinkErrorScreen(
            offline: state.uri.queryParameters['offline'] == '1'),
      ),
      // The old tile home is gone; its links land on the scanner.
      GoRoute(path: '/home', redirect: (context, state) => '/scan'),
      // Branch order is the menu order: see [ShellTab].
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            MainShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/scan',
                builder: (context, state) => const ScanScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              // The branch opens on its first route: the map. The list is
              // behind the map's List button.
              GoRoute(
                path: '/map',
                builder: (context, state) => const MapScreen(),
              ),
              GoRoute(
                path: '/near',
                builder: (context, state) => const NearYouScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/my-dogs',
                builder: (context, state) => const MyDogsScreen(),
              ),
            ],
          ),
          // Add dog is an action, not a place (round 8, G3): its tab presents
          // `/register` over the tabs. The branch stays, empty, so the tab
          // indexes ([ShellTab]) don't move; nothing ever goes to it.
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/add-dog-tab',
                redirect: (context, state) => '/scan',
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              // You: yourself and the board (round 8, B1). Settings is
              // pushed from its gear, over the tabs.
              GoRoute(
                path: '/you',
                builder: (context, state) => const YouScreen(),
              ),
            ],
          ),
        ],
      ),
      // Full screen: deletion is a screen rather than a dialog because its
      // explanation is the point.
      GoRoute(
        path: '/finishing',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const FinishingSetupScreen(),
      ),
      GoRoute(
        path: '/confirm-age',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const AgeGateScreen(),
      ),
      GoRoute(
        path: '/settings',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/settings/notifications',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const NotificationsSettingsScreen(),
      ),
      GoRoute(
        path: '/settings/about/:page',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            AboutPage(page: state.pathParameters['page']!),
      ),
      GoRoute(
        path: '/settings/delete-account',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const DeleteAccountScreen(),
      ),
      GoRoute(
        path: '/settings/review',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SightingsReviewScreen(),
      ),
      // Add dog: a full-screen modal over the tabs (album or camera ->
      // Details -> celebration). Always pushed, so Cancel and Done return to
      // where it was opened from.
      GoRoute(
        path: '/register',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => CupertinoPage<void>(
          key: state.pageKey,
          name: kAddDogRouteName,
          fullscreenDialog: true,
          // A CupertinoPage skips the theme's page transition, so it brings
          // its own grid paper (R9-1).
          child: const NotebookPaper(child: RegisterScreen()),
        ),
      ),
      GoRoute(
        path: '/dog/:dogId',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            DogProfileScreen(dogId: state.pathParameters['dogId']!),
      ),
    ],
  );

  // A tapped notification opens its dog once the person is in the app:
  // signed in, past the 18+ question, not on sign-in (L19). Taps are kept
  // from launch (pendingPushTapProvider) and checked again on every move.
  var gone = false;
  void openTap({bool settled = false}) {
    if (gone || ref.read(pendingPushTapProvider) == null) return;
    if (ref.read(authControllerProvider).value == null) return;
    final now = router.routerDelegate.currentConfiguration;
    if (now.isEmpty || _outsideApp.contains(now.uri.path)) return;
    final toTab = _tabPages.contains(ref.read(pendingPushTapProvider)?.route);
    if (toTab) {
      // Switching closes a page open over the tabs, and a dog half added or
      // edited with it: wait until they are back on a tab.
      if (now.matches.length != 1 || now.matches.first is! ShellRouteMatch) {
        return;
      }
      // One page may be closing for the next (a new dog's page): look again
      // once that is done.
      if (!settled) {
        WidgetsBinding.instance
          ..addPostFrameCallback((_) => openTap(settled: true))
          ..scheduleFrame();
        return;
      }
    }
    final tap = ref.read(pendingPushTapProvider.notifier).take();
    if (tap == null) return;
    final target = tap.route ?? '/dog/${tap.dogId}';
    if (toTab) {
      router.go(target);
    } else {
      unawaited(router.push(target));
    }
  }

  void later() => scheduleMicrotask(openTap);
  final VoidCallback onMove = later;
  ref.listen(pendingPushTapProvider, (_, _) => later(), fireImmediately: true);
  ref.listen(authControllerProvider, (_, _) => later());
  router.routerDelegate.addListener(onMove);
  ref.onDispose(() {
    gone = true;
    router.routerDelegate.removeListener(onMove);
    router.dispose();
    refresh.dispose();
  });
  return router;
});
