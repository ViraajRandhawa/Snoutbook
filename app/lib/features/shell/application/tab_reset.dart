import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One tap on the bottom-menu tab that is already showing (round 5). The
/// shell first returns that tab's navigator to its first screen, then sends
/// this, so the screen can return to its own default state too: a fresh
/// scan, an empty Add dog, the top of a list.
///
/// A new object every time, so two taps in a row are two events.
@immutable
class TabReset {
  const TabReset(this.tab, this.seq);

  /// The branch index ([ShellTab]) that was tapped again.
  final int tab;

  /// Counts the taps, so a test can tell one from the next.
  final int seq;

  @override
  String toString() => 'TabReset(tab: $tab, seq: $seq)';
}

/// The last [TabReset], or null before the first. Screens don't read this
/// directly: they call [TabResetRef.onTabReset] in `build`.
final tabResetProvider =
    NotifierProvider<TabResetNotifier, TabReset?>(TabResetNotifier.new);

class TabResetNotifier extends Notifier<TabReset?> {
  @override
  TabReset? build() => null;

  /// Sent by the shell. Anything else (a test, a deep link) may send it too.
  void reset(int tab) => state = TabReset(tab, (state?.seq ?? 0) + 1);
}

extension TabResetRef on WidgetRef {
  /// Runs [onReset] each time the person taps [tab] (a [ShellTab] index)
  /// while it is already showing. Call it from `build`, like `ref.listen`:
  ///
  /// ```dart
  /// @override
  /// Widget build(BuildContext context) {
  ///   ref.onTabReset(ShellTab.scan, _reset);
  ///   ...
  /// }
  /// ```
  ///
  /// It runs after the tab's navigator is back on its first screen, so
  /// [onReset] only has to clear the screen's own state. It never runs for
  /// a tap that switches tabs, which keeps each tab as it was left.
  void onTabReset(int tab, VoidCallback onReset) {
    listen<TabReset?>(tabResetProvider, (_, next) {
      if (next != null && next.tab == tab) onReset();
    });
  }
}
