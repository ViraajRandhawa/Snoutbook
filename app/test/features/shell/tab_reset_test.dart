import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/shell/application/tab_reset.dart';
import 'package:pawid/features/shell/presentation/main_shell.dart';

class _Listener extends ConsumerWidget {
  const _Listener({required this.tab, required this.onReset});

  final int tab;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.onTabReset(tab, onReset);
    return const SizedBox.shrink();
  }
}

void main() {
  testWidgets('a screen hears every reset of its own tab, and only those',
      (tester) async {
    var scans = 0;
    var maps = 0;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Column(children: [
        _Listener(tab: ShellTab.scan, onReset: () => scans++),
        _Listener(tab: ShellTab.map, onReset: () => maps++),
      ]),
    ));
    final reset = container.read(tabResetProvider.notifier);
    reset.reset(ShellTab.scan);
    reset.reset(ShellTab.scan);
    reset.reset(ShellTab.map);
    reset.reset(ShellTab.you);
    await tester.pump();
    expect(scans, 2, reason: 'two taps in a row are two resets');
    expect(maps, 1);
  });

  test('each reset is a new event with a rising count', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(tabResetProvider), isNull);
    container.read(tabResetProvider.notifier).reset(ShellTab.addDog);
    final first = container.read(tabResetProvider)!;
    container.read(tabResetProvider.notifier).reset(ShellTab.addDog);
    final second = container.read(tabResetProvider)!;
    expect(first.tab, ShellTab.addDog);
    expect(second.seq, first.seq + 1);
    expect(identical(first, second), isFalse);
  });
}
