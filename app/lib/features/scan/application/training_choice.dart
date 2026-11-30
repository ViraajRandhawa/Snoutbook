import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/application/auth_controller.dart';

/// Where [uid]'s "may teach Snoutbook" choice is kept on this phone. Per
/// account, so nobody inherits someone else's yes.
String trainingChoiceKey(String uid) => 'trainingOk.$uid';

/// Whether picked photos may be used to teach Snoutbook: off unless this
/// person turned it on themselves, on the pick screen or in Settings. It only
/// affects picks made from now on; each pick carries the choice as it was.
class TrainingChoice extends Notifier<bool> {
  String? _uid;
  bool _touched = false;

  @override
  bool build() {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    _uid = uid;
    _touched = false;
    if (uid != null) unawaited(_load(uid));
    return false;
  }

  Future<void> _load(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _uid != uid || _touched) return;
      if (prefs.getBool(trainingChoiceKey(uid)) == true) state = true;
    } on Object {
      // Unreadable means off.
    }
  }

  Future<void> set(bool on) async {
    final uid = _uid;
    if (uid == null) return;
    _touched = true;
    state = on;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (on) {
        await prefs.setBool(trainingChoiceKey(uid), true);
      } else {
        await prefs.remove(trainingChoiceKey(uid));
      }
    } on Object {
      // Kept for this session only.
    }
  }
}

final trainingChoiceProvider =
    NotifierProvider<TrainingChoice, bool>(TrainingChoice.new);
