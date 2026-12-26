import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons/phosphor_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/announced.dart';
import '../../../core/widgets/heading.dart';
import '../application/auth_controller.dart';
import '../application/claim_gate.dart';

/// How long a check may take before the screen says what it is waiting
/// for: most are over by then, and look like the splash.
const kFinishingQuiet = Duration(seconds: 2);

/// Shown while the old app's account moves over (M30, L20): after
/// [kClaimWait] without an answer, Try again and Sign out.
class FinishingSetupScreen extends ConsumerStatefulWidget {
  const FinishingSetupScreen({super.key});

  @override
  ConsumerState<FinishingSetupScreen> createState() =>
      _FinishingSetupScreenState();
}

class _FinishingSetupScreenState extends ConsumerState<FinishingSetupScreen> {
  var _quiet = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(kFinishingQuiet, () => setState(() => _quiet = false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = ref.watch(claimGateProvider) == ClaimGate.failed;
    if (_quiet && !failed) {
      return const Scaffold(
          body: Loading(child: Center(child: CircularProgressIndicator())));
    }
    final muted =
        theme.textTheme.bodyLarge?.copyWith(color: context.snout.inkMuted);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            // Scrolls: at large text the buttons are below a small screen.
            child: SingleChildScrollView(
              padding:
                  const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
              child: ReadApart(child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(PhosphorIcons.dog(), size: 56, color: context.snout.ink),
                  const SizedBox(height: 18),
                  Heading(Text(failed ? 'Setup isn’t finished' : 'Finishing setup',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium)),
                  const SizedBox(height: AppSpace.s),
                  Text(
                    failed
                        ? 'Your account from the old app hasn’t moved over '
                            'yet. Check your connection and try again.'
                        : 'Moving your account over from the old app.',
                    textAlign: TextAlign.center,
                    style: muted,
                  ),
                  const SizedBox(height: AppSpace.l),
                  if (!failed)
                    const Loading(child: Center(child: CircularProgressIndicator()))
                  else ...[
                    FilledButton(
                      key: const Key('claim-retry'),
                      onPressed: () =>
                          ref.read(claimGateProvider.notifier).retry(),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48)),
                      child: const Text('Try again'),
                    ),
                    const SizedBox(height: AppSpace.s),
                    TextButton(
                      onPressed: () => unawaited(
                          ref.read(authControllerProvider.notifier).signOut()),
                      child: const Text('Sign out'),
                    ),
                  ],
                ],
              )),
            ),
          ),
        ),
      ),
    );
  }
}
