import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/env/backend.dart';
import '../supabase/client.dart';
import '../supabase/supabase_username_repository.dart';

/// What the server says about a username (`username_status` / `set_username`,
/// migration 20261215190000_usernames.sql).
enum UsernameStatus {
  available,
  yours,
  ok,
  taken,
  invalid,
  reserved,
  tooSoon,
  rateLimited,

  /// A word this build doesn't know (a newer server).
  unknown;

  static UsernameStatus parse(Object? s) => switch (s) {
        'available' => available,
        'yours' => yours,
        'ok' => ok,
        'taken' => taken,
        'invalid' => invalid,
        'reserved' => reserved,
        'too_soon' => tooSoon,
        'rate_limited' => rateLimited,
        _ => unknown,
      };
}

/// The signed-in person's own username, null until they pick one.
class MyUsername {
  const MyUsername(this.username, this.setAt, {this.named = true});

  final String? username;
  final DateTime? setAt;

  /// The profile has a display name. False when the server stored none (say,
  /// an Apple or Google name it refused): the name sheet asks for both first.
  final bool named;

  /// One change every 30 days (the first pick is free); null when they may change now.
  DateTime? get nextChange {
    final at = setAt;
    if (username == null || at == null) return null;
    final next = at.add(const Duration(days: 30));
    return next.isAfter(DateTime.now()) ? next : null;
  }
}

/// Usernames (sb39): unique handles next to display names, which may repeat.
/// Only the Supabase backend has them; on Firebase nothing asks or shows one.
abstract class UsernameRepository {
  bool get supported;

  /// Throws when the profile can't be read (offline).
  Future<MyUsername> mine(String uid);

  /// The live check while typing.
  Future<UsernameStatus> status(String name);

  /// Claims [name] for the caller.
  Future<UsernameStatus> claim(String name);

  /// [uid]'s username, null when they have none (or it can't be read).
  Future<String?> usernameOf(String uid);
}

class NoUsernames implements UsernameRepository {
  const NoUsernames();

  @override
  bool get supported => false;

  @override
  Future<MyUsername> mine(String uid) async => const MyUsername(null, null);

  @override
  Future<UsernameStatus> status(String name) async => UsernameStatus.unknown;

  @override
  Future<UsernameStatus> claim(String name) async => UsernameStatus.unknown;

  @override
  Future<String?> usernameOf(String uid) async => null;
}

final usernameRepositoryProvider = Provider<UsernameRepository>(
  (ref) => kSupabase
      ? SupabaseUsernameRepository(ref.watch(supabaseClientProvider))
      : const NoUsernames(),
);

/// Someone's @username for a comment, a board row or "Registered by"; null
/// while loading, when they have none, or offline. Lookups asked for in the
/// same frame go to the server as one call.
final usernameOfProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, uid) async {
    if (uid.isEmpty) return null;
    try {
      return await ref.watch(usernameRepositoryProvider).usernameOf(uid);
    } on Object {
      return null; // shown without a handle, as for someone who has none
    }
  },
);
