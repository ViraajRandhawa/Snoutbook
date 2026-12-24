import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'image_pipeline.dart';

const _addDogPickKey = 'lostPhoto.addDogPick';

/// Runs [pick], the system picker opened for Add dog, with a mark on disk
/// while it is open. The mark outlives the app when Android stops it, which
/// is how [readLostPhoto] knows the photo was for Add dog.
Future<T> addDogPick<T>(Future<T> Function() pick) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return pick();
  await _markAddDogPick(true);
  try {
    return await pick();
  } finally {
    await _markAddDogPick(false);
  }
}

Future<void> _markAddDogPick(bool open) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await (open
        ? prefs.setBool(_addDogPickKey, true)
        : prefs.remove(_addDogPickKey));
  } on Object catch (e) {
    debugPrint('lost photo: not marked ($e)'); // the pick itself goes on
  }
}

/// The photo Android took away (2026-11-25, Android audit).
///
/// While the camera app is open, Android may stop Snoutbook to free memory,
/// which is common on the cheap low-RAM phones our testers use. The photo is
/// not lost: image_picker keeps it and hands it back on the next start
/// (`retrieveLostData`), without saying what it was for. Only a pick made for
/// Add dog ([addDogPick]) comes back: the shell opens Register and the wizard
/// takes it as its first photo. A profile photo or another dog's photo is
/// dropped (sb46), so it can't start a page for a new dog.
///
/// Android only; elsewhere, and on any error, there is nothing to recover.
Future<Uint8List?> readLostPhoto({
  @visibleForTesting Future<LostDataResponse> Function()? retrieve,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    // Read first in every case: this also empties image_picker's store.
    final lost = await (retrieve ?? ImagePicker().retrieveLostData)();
    final prefs = await SharedPreferences.getInstance();
    final forAddDog = prefs.getBool(_addDogPickKey) ?? false;
    await prefs.remove(_addDogPickKey);
    if (!forAddDog) return null;
    final file = lost.file ?? lost.files?.firstOrNull;
    if (lost.isEmpty || file == null) return null;
    return compute(normalizeImage, await file.readAsBytes());
  } catch (e) {
    debugPrint('lost photo: not recovered ($e)');
    return null;
  }
}

/// Injectable so widget tests never reach the plugin.
final lostPhotoReaderProvider =
    Provider<Future<Uint8List?> Function()>((ref) => readLostPhoto);

/// Holds a recovered photo until the register wizard takes it.
class LostPhotoController extends Notifier<Uint8List?> {
  @override
  Uint8List? build() {
    unawaited(ref.read(lostPhotoReaderProvider)().then((bytes) {
      if (bytes != null && ref.mounted) state = bytes;
    }));
    return null;
  }

  /// The recovered photo, once.
  Uint8List? take() {
    final bytes = state;
    state = null;
    return bytes;
  }
}

final lostPhotoProvider =
    NotifierProvider<LostPhotoController, Uint8List?>(LostPhotoController.new);
