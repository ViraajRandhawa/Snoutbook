import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The app's haptics, one method per meaning (round 8 spec §4). Call these, never
/// [HapticFeedback] directly, so the same event always feels the same.
///
/// | event                                                         | call        |
/// |---------------------------------------------------------------|-------------|
/// | tab change, segmented control, chips, zoom pill, picker value | [selection] |
/// | shutter, photo lands in strip, Add enabled, rank passes       | [light]     |
/// | pick a dog, pull-to-refresh trigger                           | [medium]    |
/// | celebration photo landing                                     | [heavy]     |
/// | reveal shows, dog added, name saved                           | [success]   |
/// | upload failed, location conflict appears                      | [warning]   |
/// | delete account / discard dog confirm                          | nothing     |
///
/// Impacts and selection use Flutter's [HapticFeedback]. Success, warning and
/// error go to UINotificationFeedbackGenerator through ios/Runner/Haptics.swift;
/// where that channel is missing (Android, tests) they fall back to an impact.
abstract final class Haptics {
  @visibleForTesting
  static const channel = MethodChannel('snoutbook/haptics');

  // Fire and forget: a haptic never holds up the UI, and callers need no
  // `unawaited` around each call.
  static void selection() => unawaited(HapticFeedback.selectionClick());
  static void light() => unawaited(HapticFeedback.lightImpact());
  static void medium() => unawaited(HapticFeedback.mediumImpact());
  static void heavy() => unawaited(HapticFeedback.heavyImpact());

  static void success() =>
      unawaited(_notify('success', HapticFeedback.mediumImpact));
  static void warning() =>
      unawaited(_notify('warning', HapticFeedback.heavyImpact));
  static void error() =>
      unawaited(_notify('error', HapticFeedback.heavyImpact));

  static Future<void> _notify(
    String kind,
    Future<void> Function() fallback,
  ) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await channel.invokeMethod<void>('notify', kind);
        return;
      } on MissingPluginException {
        // Not registered (a test, an old build): fall through.
      } on PlatformException {
        // A haptic is never worth an error.
      }
    }
    try {
      await fallback();
    } on PlatformException {
      // As above.
    }
  }
}
