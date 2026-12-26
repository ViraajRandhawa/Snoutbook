import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/images/lost_photo.dart';
import '../../../core/motion/haptics.dart';
import '../../my_dogs/application/home_fixup.dart';
import '../../notifications/application/push_service.dart';
import '../../register/application/register_wizard_controller.dart';
import '../application/tab_reset.dart';

import '../application/policy_notice.dart';
import 'name_sheet.dart';
import '../../avatar/presentation/avatar_sheet.dart';
import 'shell_menu.dart';
import '../../username/presentation/username_sheet.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/application/claim_gate.dart';
import '../../auth/presentation/account_sheet.dart';

/// Branch indexes of the main shell. The router declares the branches in this
/// order; the bottom menu shows them in its own order ([ShellMenu]).
abstract final class ShellTab {
  static const scan = 0;
  static const map = 1;
  static const myDogs = 2;
  static const addDog = 3;
  static const you = 4;
}

/// Tells descendants which main tab is showing, so a tab can stop work it
/// must not do off-screen (the camera, for one). Rebuilds dependents when the
/// tab changes.
class ShellTabScope extends InheritedWidget {
  const ShellTabScope({
    required this.index,
    required this.cover,
    required super.child,
    super.key,
  });

  final int index;

  /// The shell's own route animation. It rises above 0 while a page is pushed
  /// on the root navigator over the whole shell (a dog profile opened from a
  /// scan, say). A tab's own route never sees that, so it must come from here.
  final Animation<double>? cover;

  /// The showing tab, or null when [context] is outside the shell.
  static int? maybeIndexOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ShellTabScope>()
      ?.index;

  /// The shell's cover animation, or null outside the shell.
  static Animation<double>? coverOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ShellTabScope>()
      ?.cover;

  @override
  bool updateShouldNotify(ShellTabScope oldWidget) =>
      oldWidget.index != index || oldWidget.cover != cover;
}

/// Opens Add dog, the full-screen modal over the tabs (round 8, G3): first
/// makes sure the person has a name to add it under (R12).
Future<void> openAddDog(BuildContext context) async {
  if (!await requireAccount(context, 'add a dog') || !context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  if (!await ensureDisplayNameIn(context, container)) return;
  // What a scan handed Add dog, left behind when it was cancelled there, is
  // not this dog's: its photo, its place and its scan.
  container.read(addDogPrefillProvider.notifier).set(null);
  if (context.mounted) unawaited(GoRouter.of(context).push('/register'));
}

/// The frame every main screen sits in: the active tab's screen, with the
/// bottom menu under it. Pushed screens go on the root navigator and cover
/// this frame, menu included. Nothing ever sits over the content or the menu
/// (round 8, G4): a changed policy is a dot on You and a row in Settings, a
/// missing name a one-time sheet ([NameGate]).
class MainShell extends ConsumerStatefulWidget {
  const MainShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    // Retry a profile ensure that failed during an offline sign-in once the
    // person returns to the app.
    _lifecycle = AppLifecycleListener(onResume: () {
      unawaited(ref.read(authControllerProvider.notifier).retryEnsureProfile());
      // Notifications may have been turned on or off in the phone's settings.
      // Here, not in pushSyncProvider: a page over the shell pauses that one.
      // Like that one, not before the old app's account has moved over.
      final uid = ref.read(currentUserProvider)?.uid;
      if (uid != null && ref.read(claimGateProvider) == ClaimGate.settled) {
        ref.read(pushServiceProvider).returned(uid).ignore();
      }
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    // Starts the one-time fix-up of older dogs' places when the app opens
    // (round 3); My Dogs shows any it couldn't place.
    ref.watch(homeFixupProvider);
    // Push follows the signed-in person's choices; the router opens a tapped
    // notification's dog (routerProvider).
    ref.watch(pushSyncProvider);
    // An Add dog photo that came back after Android stopped the app reopens
    // Add dog.
    ref.listen(lostPhotoProvider, (_, photo) {
      if (photo != null) unawaited(GoRouter.of(context).push('/register'));
    });
    final index = navigationShell.currentIndex;
    return ShellTabScope(
      index: index,
      // This build sits under the root shell route, not a tab's own route.
      cover: ModalRoute.of(context)?.secondaryAnimation,
      child: AvatarGate(child: NameGate(child: UsernameGate(
        child: Scaffold(
          body: navigationShell,
          bottomNavigationBar: ShellMenu(
            currentIndex: index,
            badges: {if (ref.watch(policyNoticeProvider)) ShellTab.you},
            onSelect: (i) {
              Haptics.selection();
              // Add dog is an action, not a place: it presents over the tabs.
              if (i == ShellTab.addDog) {
                unawaited(openAddDog(context));
                return;
              }
              final again = i == index;
              // Tapping the tab you are on returns it to its first screen,
              // then tells that screen to return to its default state.
              navigationShell.goBranch(i, initialLocation: again);
              if (again) ref.read(tabResetProvider.notifier).reset(i);
            },
          ),
        ),
      ))),
    );
  }
}
