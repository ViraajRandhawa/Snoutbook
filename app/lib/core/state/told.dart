import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

/// A read as the person should hear of it.
extension Told<T> on AsyncValue<T> {
  /// Riverpod runs a failed read ten times more and calls it loading
  /// meanwhile. The database client has by then tried four times over 7 s
  /// itself, so with no signal a page stayed grey for almost two minutes
  /// (sb47). This says at once that it failed, while the retries go on
  /// behind it; what was read before stays on the screen.
  AsyncValue<T> get told {
    if (!hasError) return this;
    return hasValue
        ? AsyncData<T>(value as T)
        : AsyncError<T>(error!, stackTrace!);
  }
}

/// For a Try again: runs [invalidate] and waits until [provider] has been
/// read once more, so the button shows it. Never throws: the page tells.
Future<void> readAgain<T>(WidgetRef ref,
    ProviderListenable<AsyncValue<T>> provider, void Function() invalidate) {
  final before = ref.read(provider).error;
  final done = Completer<void>();
  late final ProviderSubscription<AsyncValue<T>> sub;
  sub = ref.listenManual(provider, (_, next) {
    // Still reading, unless this read has failed too and is being retried.
    if (next.isLoading && identical(next.error, before)) return;
    if (!done.isCompleted) done.complete();
  });
  invalidate();
  return done.future.whenComplete(sub.close);
}
