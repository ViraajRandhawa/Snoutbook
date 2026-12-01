import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/application/auth_controller.dart';

/// Stands for "not set yet". With it the app shows no notice and stores
/// nothing, and a store build is refused (`policy_date_test.dart`).
const kPolicyDatePlaceholder = '2027-01-01';

/// The "Last updated" date of the Privacy Policy this build goes out with
/// (`site/privacy.html`), as yyyy-mm-dd. Set on release day; move it only when
/// the policy changes materially, because everyone is then told once more
/// (clause 19.1).
const kPolicyDate = kPolicyDatePlaceholder;

/// Why a build with [date] must not go to people, or null.
String? policyDateProblem(String date, {required DateTime now}) {
  if (date == kPolicyDatePlaceholder) return 'kPolicyDate is not set';
  final day = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)
      ? DateTime.tryParse('${date}T00:00:00Z')
      : null;
  // A date like 2026-02-31 parses, as another day.
  if (day == null || !day.toIso8601String().startsWith(date)) {
    return 'kPolicyDate $date is not a date';
  }
  if (date.compareTo('2026-12-01') < 0) {
    return 'kPolicyDate $date is before the policy that changed';
  }
  // A day's grace: the release day starts in India before it does in UTC.
  if (day.isAfter(now.toUtc().add(const Duration(days: 1)))) {
    return 'kPolicyDate $date is in the future';
  }
  return null;
}

/// [kPolicyDate], replaceable in tests and the emulator tour.
final policyDateProvider = Provider<String>((ref) => kPolicyDate);

/// Where the date of the last policy [uid] was told of, or accepted, on this
/// phone is kept.
String policySeenKey(String uid) => 'policySeen.$uid';

/// Whether the signed-in person still has to be told that the Privacy Policy
/// changed.
class PolicyNotice extends Notifier<bool> {
  String? _uid;
  final _told = <String>{};

  @override
  bool build() {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    final date = ref.watch(policyDateProvider);
    _uid = uid;
    if (uid != null && date != kPolicyDatePlaceholder) {
      unawaited(_load(uid, date));
    }
    return false;
  }

  Future<void> _load(String uid, String date) async {
    String? seen;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen = prefs.getString(policySeenKey(uid));
    } on Object {
      // Unreadable means not told.
    }
    if (!ref.mounted || _uid != uid || _told.contains(uid)) return;
    if (seen == null || seen.compareTo(date) < 0) state = true;
  }

  /// [uid] has been told of the current policy, or has just accepted it. Never
  /// throws: if it can't be stored it holds until the app is closed.
  Future<void> seen(String uid) async {
    final date = ref.read(policyDateProvider);
    if (date == kPolicyDatePlaceholder) return;
    _told.add(uid);
    if (_uid == uid) state = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(policySeenKey(uid), date);
    } on Object {
      // Told again next time.
    }
  }
}

final policyNoticeProvider =
    NotifierProvider<PolicyNotice, bool>(PolicyNotice.new);
