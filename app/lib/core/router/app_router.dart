import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/presentation/sign_in_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/dog_profile/presentation/dog_profile_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/my_dogs/presentation/my_dogs_screen.dart';
import '../../features/register/presentation/register_screen.dart';
import '../../features/scan/presentation/scan_screen.dart';

/// The app router. Auth-gating lives here as a single redirect on auth state —
/// no per-screen checks (frontend.md navigation). The router is rebuilt when the
/// coarse auth state changes; fine at this screen count.
final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authControllerProvider);
  return GoRouter(
    initialLocation: '/',
    redirect: (context, state) {
      // While auth is resolving (or errored), hold on the splash gate.
      if (auth.isLoading || auth.hasError) return null;
      final signedIn = auth.value != null;
      final atSignIn = state.matchedLocation == '/signin';
      if (!signedIn) return atSignIn ? null : '/signin';
      if (atSignIn || state.matchedLocation == '/') return '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/signin', builder: (context, state) => const SignInScreen()),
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
      GoRoute(
        path: '/dog/:dogId',
        builder: (context, state) =>
            DogProfileScreen(dogId: state.pathParameters['dogId']!),
      ),
    ],
  );
});
