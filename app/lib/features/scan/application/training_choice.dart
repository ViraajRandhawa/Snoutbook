import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/application/auth_controller.dart';
import '../../auth/application/claim_gate.dart';

/// Where [uid]'s "Let my picks teach Snoutbook" choice is kept on this phone.
/// Per account, so nobody gets someone else's choice.
String trainingChoiceKey(String uid) => 'trainingOk.$uid';

/// The phone's storage, as the choice reads and writes it.
final trainingStoreProvider = Provider<Future<SharedPreferences> Function()>(
    (_) => SharedPreferences.getInstance);

/// Whether picked photos may teach Snoutbook: on unless this person turned it
/// off, on the pick screen, in the first-pick note or in Settings. Null while
/// the stored choice isn't known, which counts as off: it could be an "off".
/// It only affects picks made from now on; each carries the choice as it was.
class TrainingChoice extends Notifier<bool?> {
  String? _uid;

  /// Counts what the person did here, so that a slower read or write never
  /// undoes it.
  int _turn = 0;

  @override
  bool? build() {
    final uid = ref.watch(currentUserProvider.select((u) => u?.uid));
    _uid = uid;
    _turn++;
    // A "no" given in the old app comes with the account: until that has
    // moved over, the choice isn't known.
    final moved = ref.watch(claimGateProvider) == ClaimGate.settled;
    if (uid != null && moved) unawaited(_load(uid, _turn));
    return null;
  }

  Future<void> _load(String uid, int turn) async {
    try {
      final prefs = await ref.read(trainingStoreProvider)();
      final stored = prefs.getBool(trainingChoiceKey(uid));
      if (ref.mounted && _turn == turn) state = stored ?? true;
    } on Object {
      // Stays unknown.
    }
  }

  /// Whether a pick [uid] makes now may teach Snoutbook.
  bool allows(String uid) => state == true && _uid == uid;

  /// Off counts at once, on only when it is stored. False when it could not be
  /// stored.
  Future<bool> set(bool on) async {
    final uid = _uid;
    if (uid == null) return false;
    final turn = ++_turn;
    if (!on) state = false;
    try {
      final prefs = await ref.read(trainingStoreProvider)();
      if (!ref.mounted) return false;
      // A later tap writes its own choice.
      if (_turn != turn) return true;
      if (!await prefs.setBool(trainingChoiceKey(uid), on)) return false;
    } on Object {
      return false;
    }
    if (on && ref.mounted && _turn == turn) state = true;
    return true;
  }
}

final trainingChoiceProvider =
    NotifierProvider<TrainingChoice, bool?>(TrainingChoice.new);
