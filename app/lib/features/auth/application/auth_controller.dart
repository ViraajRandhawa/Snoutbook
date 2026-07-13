import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/auth/app_user.dart';
import '../../../data/auth/auth_repository.dart';

/// Owns authentication state for the UI as an [AsyncValue], so loading/error
/// states cannot be forgotten (ADR-0016 / Screens). This is the one fake async
/// flow that confirms the Riverpod + `AsyncNotifier` pattern at M0.
class AuthController extends AsyncNotifier<AppUser?> {
  @override
  Future<AppUser?> build() {
    return ref.read(authRepositoryProvider).currentUser();
  }

  Future<void> signIn() async {
    state = const AsyncLoading<AppUser?>();
    state = await AsyncValue.guard<AppUser?>(
      () => ref.read(authRepositoryProvider).signIn(),
    );
  }

  Future<void> signOut() async {
    state = const AsyncLoading<AppUser?>();
    state = await AsyncValue.guard<AppUser?>(() async {
      await ref.read(authRepositoryProvider).signOut();
      return null;
    });
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AppUser?>(AuthController.new);
