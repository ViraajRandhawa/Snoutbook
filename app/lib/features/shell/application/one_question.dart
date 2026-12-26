import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a person is asked by itself after signing in (a name, a username, a
/// profile photo) takes turns. Each gate finds out for itself when to ask, and
/// without this one question opened over the other.
final oneQuestionProvider = Provider<OneQuestion>((_) => OneQuestion());

class OneQuestion {
  Future<void> _before = Future<void>.value();

  /// Runs [question] once the ones before it are answered. It may have waited,
  /// or never get its turn: only in here does it check who is signed in and
  /// whether they were asked meanwhile, and mark itself as asked. It ends when
  /// nothing of it is on the screen any more; an upload goes on after it.
  Future<void> ask(Future<void> Function() question) {
    final mine = _before.then((_) => question());
    _before = mine.then((_) {}, onError: (_) {});
    return mine;
  }
}
