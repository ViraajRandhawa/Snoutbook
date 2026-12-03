import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/images/lost_photo.dart';
import '../../my_dogs/application/home_fixup.dart';
import '../../notifications/application/push_service.dart';
import '../application/tab_reset.dart';

import 'name_notice_card.dart';
import 'policy_notice_card.dart';
import 'shell_menu.dart';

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

/// The frame every main screen sits in: the active tab's screen, with the
/// bottom menu under it. Pushed screens go on the root navigator and cover
/// this frame, menu included.
class MainShell extends ConsumerWidget {
  const MainShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Starts the one-time fix-up of older dogs' places when the app opens
    // (round 3); My Dogs shows any it couldn't place.
    ref.watch(homeFixupProvider);
    // A camera photo that came back after Android stopped the app goes to
    // Register, where it was taken.
    // Push follows the signed-in person's choices; a tapped notification
    // opens its dog.
    ref.watch(pushSyncProvider);
    ref.listen(pushTapProvider, (_, tap) {
      if (tap case AsyncData(:final value)) {
        GoRouter.of(context).push('/dog/${value.dogId}');
      }
    });
    ref.listen(lostPhotoProvider, (_, photo) {
      if (photo != null) GoRouter.of(context).go('/register');
    });
    final index = navigationShell.currentIndex;
    return ShellTabScope(
      index: index,
      // This build sits under the root shell route, not a tab's own route.
      cover: ModalRoute.of(context)?.secondaryAnimation,
      child: Scaffold(
        body: navigationShell,
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const PolicyNoticeCard(),
            NameNoticeCard(
              onOpenSettings: () => navigationShell.goBranch(ShellTab.you),
            ),
            ShellMenu(
              currentIndex: index,
              onSelect: (i) {
                final again = i == index;
                // Tapping the tab you are on returns it to its first screen,
                // then tells that screen to return to its default state.
                navigationShell.goBranch(i, initialLocation: again);
                if (again) ref.read(tabResetProvider.notifier).reset(i);
              },
            ),
          ],
        ),
      ),
    );
  }
}
