import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps an autoDispose provider for [time] after its last listener leaves,
/// so a list row scrolled out and back, or a page left and reopened at once,
/// doesn't read again and flash empty. After that the next listener reads
/// afresh. The timer ends with the provider (a container disposed in a test
/// leaves none pending).
void keepFor(Ref ref, Duration time) {
  final link = ref.keepAlive();
  Timer? timer;
  ref.onCancel(() => timer = Timer(time, link.close));
  ref.onResume(() => timer?.cancel());
  ref.onDispose(() => timer?.cancel());
}

/// How long a dog, its photos and comments outlive their page (M20, M23).
const kPageKeep = Duration(minutes: 1);
