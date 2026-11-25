import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'image_pipeline.dart';

/// The photo Android took away (2026-11-25, Android audit).
///
/// While the camera app is open, Android may stop Snoutbook to free memory,
/// which is common on the cheap low-RAM phones our testers use. The photo is
/// not lost: image_picker keeps it and hands it back on the next start
/// (`retrieveLostData`). Only the register wizard opens the camera, so a
/// photo that comes back belongs there: the shell opens Register and the
/// wizard takes it as its first photo.
///
/// Android only; elsewhere, and on any error, there is nothing to recover.
Future<Uint8List?> readLostPhoto() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final lost = await ImagePicker().retrieveLostData();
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
