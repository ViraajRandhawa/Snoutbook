import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Set once [uid] has seen the first-time note about picks and gone on. Per
/// account: someone else seeing it on this phone is not them. Whoever saw the
/// note from before teaching was on by default sees this one too.
String pickNoteSeenKey(String uid) => 'teachingNoteSeen.$uid';

/// A mark that this install showed the note, kept where neither Android nor iOS
/// backs up.
abstract interface class PickNoteMark {
  Future<bool> exists(String uid);
  Future<void> set(String uid);
}

/// An empty file in the app's cache folder: Android's Auto Backup and device
/// transfer and iOS's backups all leave that folder out. The phone may empty it
/// to make room, and then the note is shown once more.
class CacheNoteMark implements PickNoteMark {
  const CacheNoteMark([this._folder = getApplicationCacheDirectory]);

  final Future<Directory> Function() _folder;

  Future<File> _file(String uid) async =>
      File('${(await _folder()).path}/${pickNoteSeenKey(uid)}');

  @override
  Future<bool> exists(String uid) async => (await _file(uid)).exists();

  @override
  Future<void> set(String uid) async {
    await (await _file(uid)).create(recursive: true);
  }
}

final pickNoteMarkProvider =
    Provider<PickNoteMark>((_) => const CacheNoteMark());

/// Whether the first-time note was seen. It is the note that tells a person
/// their picks teach, so a restored backup, whose teaching choice can be older
/// than an "off" or missing, must not say it was: the phone's storage, which a
/// backup brings back, and the mark, which it doesn't, must both say so.
/// Anything unreadable counts as not seen.
class PickNoteSeen {
  const PickNoteSeen(this._mark);

  final PickNoteMark _mark;

  Future<bool> by(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(pickNoteSeenKey(uid)) == true &&
          await _mark.exists(uid);
    } on Object {
      return false;
    }
  }

  Future<void> save(String uid) async {
    try {
      await (await SharedPreferences.getInstance())
          .setBool(pickNoteSeenKey(uid), true);
      await _mark.set(uid);
    } on Object {
      // Seeing the note twice is harmless.
    }
  }
}

final pickNoteSeenProvider =
    Provider<PickNoteSeen>((ref) => PickNoteSeen(ref.watch(pickNoteMarkProvider)));
