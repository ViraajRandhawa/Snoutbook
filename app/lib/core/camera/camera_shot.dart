import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../location/scan_place.dart';

/// Where a [CameraShot] came from.
enum ShotSource {
  /// Taken now in Snoutbook's own camera.
  camera,

  /// Picked from the photo library (the album page or the system picker).
  library,
}

/// One photo of a dog, ready to upload: the camera's and the album page's
/// single currency, for Scan and Add Dog alike.
///
/// [bytes] have already been through `normalizeImage` (ADR-0014): longest edge
/// 1280 px, JPEG, **no EXIF**. Anything the original knew about place and time
/// was read before that and is kept here, on the phone only.
@immutable
class CameraShot {
  const CameraShot({
    required this.bytes,
    required this.source,
    this.takenAt,
    this.photoPlace,
  });

  final Uint8List bytes;
  final ShotSource source;

  /// Camera: the shutter time. Library: when the photo was taken (PhotoKit's
  /// creation date or the EXIF date), or null when nothing says.
  final DateTime? takenAt;

  /// Library only: where the photo was taken (PhotoKit location or EXIF GPS),
  /// read before the GPS was stripped. Null for camera shots: where the phone
  /// is now is the caller's business (R11 "here now").
  final ScanPlace? photoPlace;

  // No toString with the place: it must not end up in a log.
  @override
  String toString() => 'CameraShot(${source.name}, ${bytes.length} B)';
}

/// The most photos one dog can have (WizardState.maxBodyPhotos).
const int kMaxDogPhotos = 5;

/// Next lights up at this many photos.
const int kMinDogPhotos = 2;

/// Moves the shot at [index] to the front, where the key photo lives. The list
/// order is the display order everywhere, and `shots[0]` is the KEY.
List<CameraShot> makeKey(List<CameraShot> shots, int index) {
  if (index <= 0 || index >= shots.length) return List.of(shots);
  return [shots[index], ...shots.sublist(0, index), ...shots.sublist(index + 1)];
}
