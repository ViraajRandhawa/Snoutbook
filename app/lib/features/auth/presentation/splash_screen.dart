import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/notebook/notebook_message.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../data/users/age_confirmation_repository.dart';
import '../application/auth_controller.dart';

/// SPLASH / AUTH-GATE (S-01), shown while auth and the 18+ check resolve.
/// When launching offline (airplane mode) and neither can finish, shows a
/// clear offline message with a retry button instead of an endless skeleton.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final uid = auth.value?.uid;
    final age = uid == null ? null : ref.watch(ageConfirmedProvider(uid));
    final authFailed = auth.hasError && !auth.hasValue;
    final ageFailed = age != null && age.hasError && !age.hasValue;

    if (authFailed || ageFailed) {
      final t = context.snout;
      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            child: NotebookMessage(
              key: const Key('splash-offline'),
              title: 'You appear to be offline',
              subtitle: 'Check your connection and try again.',
              action: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(PhosphorIcons.wifiSlash(), size: 28, color: t.inkMuted),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('splash-retry'),
                    onPressed: () {
                      if (authFailed) ref.invalidate(authControllerProvider);
                      if (ageFailed && uid != null) {
                        ref.invalidate(ageConfirmedProvider(uid));
                      }
                    },
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return const Scaffold(
      body: Loading(child: Center(child: SkeletonBlock(width: 160, height: 28))),
    );
  }
}
