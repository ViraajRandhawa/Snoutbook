import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/users/age_confirmation_repository.dart';
import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/presentation/age_gate_screen.dart';
import '../../features/auth/presentation/create_account_screen.dart';
import '../../features/auth/presentation/sign_in_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/board/presentation/you_screen.dart';
import '../../features/confirmations/presentation/sightings_review.dart';
import '../../features/dog_profile/presentation/dog_profile_screen.dart';
import '../../features/map/presentation/map_screen.dart';
import '../../features/near_you/presentation/near_you_screen.dart';
import '../../features/my_dogs/presentation/my_dogs_screen.dart';
import '../../features/register/presentation/register_screen.dart';
import '../../features/scan/presentation/scan_screen.dart';
import '../../features/settings/presentation/about_page.dart';
import '../../features/settings/presentation/delete_account_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/shell/presentation/main_shell.dart';
import '../widgets/notebook/notebook_paper.dart';

/// The app router. Auth-gating lives here as a single redirect on auth state —
/// no per-screen checks (frontend.md navigation). The router is rebuilt when the
/// coarse auth state changes; fine at this screen count.
///
/// Shape (camera-first shell, 2026-11-14): a signed-in person lands on the
/// scanner. The four main tabs share one bottom menu ([MainShell]); each tab
/// keeps its place. Sign-in and full-screen pages sit on the root navigator
/// and cover the menu.
final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authControllerProvider);
  // Keyed by uid, so one account's answer is never shown to the next.
  final uid = auth.value?.uid;
  final age = uid == null ? null : ref.watch(ageConfirmedProvider(uid));
  // Full-screen routes are parented here so they cover the shell and its menu.
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    redirect: (context, state) {
      // While auth is resolving, hold wherever we are (the splash gate).
      if (auth.isLoading) return null;
      // An auth *error* must land on the sign-in screen, which is the only
      // place that can explain it and offer a retry. Returning null here used
      // to strand the user on the splash spinner forever — invisible failure,
      // which is the worst kind. `FakeAuthRepository` never errored, so this
      // only surfaced once real auth was wired (TD-BETA-AUTH).
      if (auth.hasError) {
        return state.matchedLocation == '/signin' ? null : '/signin';
      }
      final signedIn = auth.value != null;
      // The two screens a signed-out person may see (S-02 sign-in, S-03
      // create account).
      final atAuthScreen = state.matchedLocation == '/signin' ||
          state.matchedLocation == '/signup';
      if (!signedIn) return atAuthScreen ? null : '/signin';
      // Snoutbook is 18+ (launch-compliance row 21): every account confirms
      // once before anything else. Until we know, hold on the splash.
      if (age == null || !age.hasValue) {
        return state.matchedLocation == '/' ? null : '/';
      }
      if (age.value != true) {
        return state.matchedLocation == '/confirm-age' ? null : '/confirm-age';
      }
      if (atAuthScreen ||
          state.matchedLocation == '/' ||
          state.matchedLocation == '/confirm-age' ||
          state.matchedLocation == '/home') {
        // The scanner is the first screen, at launch and after sign-in.
        return '/scan';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/signin', builder: (context, state) => const SignInScreen()),
      GoRoute(
        path: '/signup',
        builder: (context, state) => const CreateAccountScreen(),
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
});
