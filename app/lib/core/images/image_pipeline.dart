import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'image_capture.dart';

/// F-004: the one image pipeline every capture flow uses (registration photos,
/// nose prints, scan captures). Centralizing it makes ADR-0014's privacy
/// guarantee — EXIF/GPS never leaves the device — a property of *code
/// structure*, not developer discipline.

/// ADR-0014 constants. Changing these is a decision, not a tweak.
const int kMaxImageEdge = 1280;
const int kJpegQuality = 80;

/// The capture entry point screens actually call, injectable so widget tests
/// can drive capture flows without a platform camera.
final imageCaptureProvider = Provider<Future<Uint8List?> Function(ImageSource)>(
  (ref) => captureAndPrepare,
);

/// Captures (camera) or picks (gallery) a photo and returns upload-ready,
/// privacy-safe JPEG bytes, or null if the person cancelled.
///
/// Every byte array this returns has passed [normalizeImage] — there is no
/// path from a camera or gallery to the network that skips it.
Future<Uint8List?> captureAndPrepare(ImageSource source) async {
  final raw = await captureImage(source);
  if (raw == null) return null;
  return normalizeImage(raw);
}

/// Normalizes [bytes] per ADR-0014: longest edge ≤ [kMaxImageEdge] px, JPEG
/// quality [kJpegQuality], and **zero EXIF fields** in the output — the decode →
/// re-encode drops metadata, and the explicit exif reset guards against the
/// encoder preserving it (package:image copies exif into JPEGs it writes).
///
/// Pure Dart (package:image) rather than a platform compression plugin, so this
/// exact code runs identically on iOS/Android/web *and* in VM unit tests —
/// which is what lets the privacy assertion (F004-T5) live in the standard
/// gates instead of on a device we may not have.
///
/// Throws [FormatException] if [bytes] isn't a decodable image.
Uint8List normalizeImage(Uint8List bytes) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    // Some format probes throw on truncated garbage instead of returning null.
    decoded = null;
  }
  if (decoded == null) {
    throw const FormatException('Not a decodable image');
  }

  var image = decoded;
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > kMaxImageEdge) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? kMaxImageEdge : null,
      height: image.height > image.width ? kMaxImageEdge : null,
      interpolation: img.Interpolation.linear,
    );
  }

  // The privacy line (ADR-0014): whatever metadata the source carried — GPS,
  // device identifiers, timestamps — none of it survives.
  image.exif = img.ExifData();

  return Uint8List.fromList(img.encodeJpg(image, quality: kJpegQuality));
}
