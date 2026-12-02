import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/features/shell/application/policy_notice.dart';

/// Set by the workflows that make a build for people (`workflow_dispatch`).
const _storeBuild = bool.fromEnvironment('STORE_BUILD');

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);

  test('a date that has come is fine', () {
    expect(policyDateProblem('2026-12-01', now: now), isNull);
    expect(policyDateProblem('2026-12-10', now: now), isNull);
    expect(policyDateProblem('2026-12-11', now: now), isNull);
  });

  test('the placeholder, a wrong date and a date to come are refused', () {
    for (final bad in [
      kPolicyDatePlaceholder,
      '',
      '1 December 2026',
      '2026-12-1',
      '2027-02-31',
      '2026-11-30',
      '2026-12-12',
    ]) {
      expect(policyDateProblem(bad, now: now), isNotNull, reason: bad);
    }
    // Still refused after the placeholder's own day.
    expect(policyDateProblem(kPolicyDatePlaceholder, now: DateTime.utc(2028)),
        isNotNull);
  });

  test('a build for people has the policy date set', () {
    expect(policyDateProblem(kPolicyDate, now: DateTime.now()), isNull);
  }, skip: _storeBuild ? false : 'only for a store build');
}
