import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/users/username_repository.dart';
import '../../auth/application/auth_controller.dart';

/// Longest username, as `profiles_username_shape` allows.
const kMaxUsernameLength = 20;

/// The server's shape rules (username_problem() in migration
/// 20261215190000_usernames.sql), for an answer while typing. The server
/// decides; this only saves a round trip. Null when [raw] could be a username
/// (or nothing is typed yet).
String? usernameShapeHint(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return null;
  if (v.runes.any((r) => r > 0x7f) || RegExp(r'[^A-Za-z0-9_.]').hasMatch(v)) {
    return 'Use only a–z, 0–9, _ and .';
  }
  if (!RegExp('^[A-Za-z]').hasMatch(v)) return 'Start with a letter.';
  if (v.length < 3) return 'At least 3 characters.';
  if (v.length > kMaxUsernameLength) return 'At most $kMaxUsernameLength characters.';
  if (v.contains('..')) return 'No two dots in a row.';
  if (v.endsWith('.')) return "It can't end with a dot.";
  return null;
}

/// A first guess at a username from someone's display name: lower case, a-z
/// and digits, spaces as "_". Empty when the name has too few of those (a
/// name in Gurmukhi or Devanagari, say). Never from the email: that would
/// put part of it in front of everyone.
String suggestUsername(String? displayName) {
  var s = (displayName ?? '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp('[^a-z0-9_.]'), '')
      .replaceAll(RegExp('[_.]{2,}'), '_')
      .replaceFirst(RegExp('^[^a-z]+'), '');
  if (s.length > kMaxUsernameLength) s = s.substring(0, kMaxUsernameLength);
  s = s.replaceFirst(RegExp(r'[_.]+$'), '');
  return s.length >= 3 && usernameShapeHint(s) == null ? s : '';
}

/// What to tell someone about a status from the server.
String usernameStatusText(UsernameStatus s, {DateTime? nextChange}) => switch (s) {
      UsernameStatus.available => 'Free to use.',
      UsernameStatus.yours || UsernameStatus.ok => 'This one is yours.',
      UsernameStatus.taken => 'Someone already has that one.',
      UsernameStatus.invalid => 'Use 3 to 20 of a–z, 0–9, _ and ., starting with a letter.',
      UsernameStatus.reserved => "That one can't be used. Try another.",
      UsernameStatus.tooSoon => nextChange == null
          ? 'You can change your username once every 30 days.'
          : 'You can change it again on ${shortDate(nextChange)}.',
      UsernameStatus.rateLimited => 'Too many tries. Wait a minute and try again.',
      UsernameStatus.unknown => "Couldn't check. Try again.",
    };

String shortDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]}';
}

/// The signed-in person's username. Null signed out, offline, or where
/// usernames don't exist (Firebase): then nothing about usernames shows.
final myUsernameProvider = FutureProvider.autoDispose<MyUsername?>((ref) async {
  final repo = ref.watch(usernameRepositoryProvider);
  final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
  if (uid == null || !repo.supported) return null;
  try {
    return await repo.mine(uid);
  } on Object catch (e) {
    debugPrint('my username: $e');
    return null;
  }
});
