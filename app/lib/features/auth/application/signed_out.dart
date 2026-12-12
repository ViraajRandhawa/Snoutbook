import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether people without an account may look around (ADR-0051). main() turns
/// it on for the Supabase backend, which has the read rules for it; the frozen
/// Firebase backend keeps its sign-in wall.
final signedOutBrowsingProvider = Provider<bool>((ref) => false);

/// True while the account sheet is open: the router then leaves the page
/// underneath alone, so signing in doesn't move the person.
class SigningInPlace extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool open) => state = open;
}

final signingInPlaceProvider =
    NotifierProvider<SigningInPlace, bool>(SigningInPlace.new);
