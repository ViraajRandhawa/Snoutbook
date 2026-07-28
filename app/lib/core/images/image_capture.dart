import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// Captures a photo from the camera or gallery and returns the raw encoded
/// bytes, or null if the user cancelled. Works on mobile and web (image_picker
/// returns bytes on both).
///
/// **Deliberately does no resizing or re-encoding** (BUG-014). It used to pass
/// `maxWidth/maxHeight: 1024, imageQuality: 70`, which made the picker a second,
/// hidden normalizer: a registration photo went 1024 px @ q70 and was *then*
/// re-encoded at q80 by `normalizeImage`, while a live camera scan went straight
/// to `normalizeImage` at 1280 px @ q80. Two different pixel pipelines, both
/// reached through call sites that had been unified — which is why BUG-007's fix
/// looked complete and `image_pipeline.dart`'s "one pipeline" header comment was
/// true of the call sites and false of the pixels. `kMaxImageEdge = 1280` was
/// dead for every picker-based path.
///
/// The measured divergence was ~0.998 cosine — real, but an order of magnitude
/// below what could flip a band — so this is a contract fix, not a match fix.
/// One decode, one resize, one encode, in [normalizeImage], for every path.
Future<Uint8List?> captureImage(ImageSource source) async {
  final picker = ImagePicker();
  final file = await picker.pickImage(source: source);
  if (file == null) return null;
  return file.readAsBytes();
}
