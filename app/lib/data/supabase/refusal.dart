import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../ai_client/ai_client.dart' show PhotoNotAllowedException;

/// A write the server refused on purpose, in words for the person (H3).
///
/// One map from Postgres error code to message for every screen that writes:
/// Add dog, Edit, photos, and pick and scan. A screen shows [message]; when
/// [refusalOf] gives null the failure was not a refusal (no connection, a
/// timeout, a server error) and the screen keeps its own "check your
/// connection" line, with the same tap as the retry.
@immutable
class Refusal {
  const Refusal(this.message, {this.retry = false});

  final String message;

  /// Whether the same tap, unchanged, can work later. False for a limit, a
  /// rule or a detail that has to change first.
  final bool retry;
}

/// A word the filter refuses, in what the person wrote about a dog.
const kDogWordsMessage = 'There are words we don’t allow in the name, notes or '
    'place. Please change them and try again.';

/// What [error] means to the person, or null if it is no refusal.
Refusal? refusalOf(Object error) {
  if (error is PhotoNotAllowedException) return Refusal(error.message);
  if (error is! sb.PostgrestException) return null;
  final m = error.message;
  switch (error.code) {
    case '42501':
      if (m.contains('sign in')) return _signedOut;
      // submit_pick: the scan's receipt expired or has no area.
      if (m.contains('no open scan')) {
        return const Refusal('This scan can’t be saved any more. Scan again.');
      }
      return const Refusal('Snoutbook didn’t allow that from your account.');
    case 'PGRST301' || 'PGRST303':
      return _signedOut;
    case 'P0429':
      if (m.contains('too many photos')) {
        return const Refusal(
            'This dog has all the photos it can have. Remove one first.');
      }
      if (m.contains('daily limit reached for dogs')) {
        return const Refusal('You’ve added as many dogs as you can today. '
            'Try again tomorrow.');
      }
      return const Refusal('You’ve reached today’s limit for that. '
          'Try again tomorrow.');
    case '23514':
      // tg_dog_words: the app checks the name and notes itself, not the place.
      if (m.contains('words not allowed')) return const Refusal(kDogWordsMessage);
      // A check constraint: a name, note or place too long, or a dog no
      // longer active.
      return const Refusal('Snoutbook couldn’t save that as it is. Shorten '
          'the name, notes or place, then try again.');
    case '23505':
      if (m.contains('dog exists')) {
        return const Refusal('This dog is already added. Look in My Dogs.');
      }
      return null;
    case '23503':
      if (m.contains('was not uploaded')) {
        return const Refusal('A photo didn’t reach Snoutbook. Try again to '
            'send it.', retry: true);
      }
      if (m.contains('no such dog')) {
        return const Refusal('This dog isn’t on Snoutbook any more.');
      }
      return null;
  }
  return null;
}

const _signedOut =
    Refusal('You’re signed out. Sign in again, then try once more.');
