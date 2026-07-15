import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// Captures a photo from the camera or gallery, downscaled on-device before it
/// ever leaves the phone (ADR-0014 intent: longest edge ~1024 px, JPEG q≈70).
/// Returns the encoded JPEG bytes, or null if the user cancelled. Works on
/// mobile and web (image_picker returns bytes on both).
///
/// Kept small on purpose so a base64 copy fits under Firestore's 1 MiB/doc limit
/// for the beta (see TD-BETA-PHOTO in dog.dart).
Future<Uint8List?> captureImage(ImageSource source) async {
  final picker = ImagePicker();
  final file = await picker.pickImage(
    source: source,
    maxWidth: 1024,
    maxHeight: 1024,
    imageQuality: 70,
  );
  if (file == null) return null;
  return file.readAsBytes();
}
