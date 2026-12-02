import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/account/account_deletion_repository.dart';

/// Taking the uploader's id off the photos may never stop an account from
/// being deleted (ADR-0043): the upkeep job clears what is left.
void main() {
  const budget = Duration(seconds: 5);
  final denied =
      FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

  test('every step runs, in order', () async {
    final done = <int>[];
    await runWithinBudget(budget, [
      for (var i = 0; i < 3; i++) () async => done.add(i),
    ]);
    expect(done, [0, 1, 2]);
  });

  test('permission denied midway ends it without an error', () async {
    final done = <int>[];
    await runWithinBudget(budget, [
      () async => done.add(0),
      () async => throw denied,
      () async => done.add(2),
    ]);
    expect(done, [0]);
  });

  test('a retry after a partial run goes on', () async {
    final left = {0, 1, 2};
    var refuse = true;
    Future<void> attempt() => runWithinBudget(budget, [
          for (final i in left.toList())
            () async {
              if (i == 1 && refuse) throw denied;
              left.remove(i);
            },
        ]);
    await attempt();
    expect(left, {1, 2});
    refuse = false;
    await attempt();
    expect(left, isEmpty);
  });

  test('a step that hangs is left behind when the budget is used up', () async {
    final done = <int>[];
    await runWithinBudget(const Duration(milliseconds: 50), [
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
      () async => done.add(1),
    ]);
    expect(done, isEmpty);
  });
}
