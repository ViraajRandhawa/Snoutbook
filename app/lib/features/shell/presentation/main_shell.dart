import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'shell_menu.dart';

/// Branch indexes of the main shell, in menu order. The router declares the
/// branches in this order.
abstract final class ShellTab {
  static const scan = 0;
  static const myDogs = 1;
  static const addDog = 2;
  static const you = 3;
}

/// Tells descendants which main tab is showing, so a tab can stop work it
/// must not do off-screen (the camera, for one). Rebuilds dependents when the
/// tab changes.
class ShellTabScope extends InheritedWidget {
  const ShellTabScope({
    required this.index,
    required super.child,
    super.key,
  });

  final int index;

  /// The showing tab, or null when [context] is outside the shell.
  static int? maybeIndexOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ShellTabScope>()
      ?.index;

  @override
  bool updateShouldNotify(ShellTabScope oldWidget) => oldWidget.index != index;
}

/// The frame every main screen sits in: the active tab's screen, with the
/// bottom menu under it. Pushed screens go on the root navigator and cover
/// this frame, menu included.
class MainShell extends StatelessWidget {
  const MainShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final index = navigationShell.currentIndex;
    return ShellTabScope(
      index: index,
      child: Scaffold(
        body: navigationShell,
        bottomNavigationBar: ShellMenu(
          currentIndex: index,
          // Tapping the tab you are on returns it to its first screen.
          onSelect: (i) =>
              navigationShell.goBranch(i, initialLocation: i == index),
        ),
      ),
    );
  }
}
