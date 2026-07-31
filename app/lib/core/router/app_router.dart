import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/presentation/create_account_screen.dart';
import '../../features/auth/presentation/sign_in_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/chat/presentation/chat_room_screen.dart';
import '../../features/chat/presentation/house_rules_screen.dart';
import '../../features/chat/presentation/paw_pack_chats_screen.dart';
import '../../features/dog_profile/presentation/dog_profile_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/my_dogs/presentation/my_dogs_screen.dart';
import '../../features/register/presentation/register_screen.dart';
import '../../features/scan/presentation/scan_screen.dart';
import '../../features/settings/presentation/delete_account_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';

/// The app router. Auth-gating lives here as a single redirect on auth state —
/// no per-screen checks (frontend.md navigation). The router is rebuilt when the
/// coarse auth state changes; fine at this screen count.
final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authControllerProvider);
  return GoRouter(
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
      if (atAuthScreen || state.matchedLocation == '/') return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/signin', builder: (context, state) => const SignInScreen()),
      GoRoute(
        path: '/signup',
        builder: (context, state) => const CreateAccountScreen(),
      ),
      GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
      GoRoute(path: '/scan', builder: (context, state) => const ScanScreen()),
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: '/my-dogs',
        builder: (context, state) => const MyDogsScreen(),
      ),
      // Declared before '/settings' has any dynamic children; deletion is a
      // full screen rather than a dialog because its explanation is the point.
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/settings/delete-account',
        builder: (context, state) => const DeleteAccountScreen(),
      ),
      GoRoute(
        path: '/chats',
        builder: (context, state) => const PawPackChatsScreen(),
      ),
      // Declared before '/chats/:roomId' — go_router matches in order, and
      // 'house-rules' must not be read as a room slug.
      GoRoute(
        path: '/chats/house-rules',
        builder: (context, state) => const HouseRulesScreen(),
      ),
      GoRoute(
        path: '/chats/:roomId',
        builder: (context, state) =>
            ChatRoomScreen(roomId: state.pathParameters['roomId']!),
      ),
      GoRoute(
        path: '/dog/:dogId',
        builder: (context, state) =>
            DogProfileScreen(dogId: state.pathParameters['dogId']!),
      ),
    ],
  );
});
