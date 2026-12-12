import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../location/photo_location.dart';
import '../location/scan_place.dart';
import 'image_capture.dart';
import 'key_frame.dart';

/// F-004: the one image pipeline every capture flow uses (registration photos,
/// profile photos, scan captures). Centralizing it makes ADR-0014's privacy
/// guarantee — EXIF/GPS never leaves the device — a property of *code
/// structure*, not developer discipline.

/// ADR-0014 constants. Changing these is a decision, not a tweak.
const int kMaxImageEdge = 1280;
const int kJpegQuality = 80;

/// The longest edge the photo picker and the album are asked for (sb33). A
/// picked iPhone photo used to arrive full size (12-48 MP, HEIC turned into a
/// quality-100 JPEG) and take package:image seconds to decode; the phone
/// shrinks it natively in a fraction of that. No quality is set, so the
/// picker's JPEG stays near-lossless and [normalizeImage] still does the one
/// resize to [kMaxImageEdge] and the one real encode (BUG-014). The picker
/// keeps the photo's EXIF, so the place is still read before it is stripped.
const double kPickEdge = 2048;

/// The denormalized hero thumbnail written onto the dog document
/// (`photoBase64`), sized for the largest place it is ever drawn — the
/// profile's 240 dp fallback on a 3x screen.
///
/// Bounded on purpose (BUG-015). The hero used to be the *full* normalized
/// photo base64-encoded into the dog doc, so its size was decided entirely by
/// photo content with no guard at all: measured real photographs land at
/// 236,000–492,000 characters against `firestore.rules`' 900,000-char cap and
/// Firestore's 1 MiB document limit — roughly 2× headroom, held by luck rather
/// than by design, on a document every dog in the list view downloads.
///
/// A thumbnail is all any of the three call sites ever needed, and it makes the
/// bound explicit. Note what this is *not*: an earlier version of this comment
/// claimed a detailed photo could blow the limit outright and fail the whole
/// atomic registration. That was measured against a synthetic fixture harsher
/// than any camera output and is retracted — see the BUG-015 correction note in
/// `docs/07-tracking/bugs.md`.
const int kThumbnailEdge = 512;

/// Quality ladder, tried in order until the encoded thumbnail fits
/// [kMaxHeroBytes]. A fixed quality is not enough on its own: how many bytes a
/// JPEG costs depends on the *content*, and a high-texture frame (gravel, grass,
/// fur) can be several times a smooth one at identical dimensions and quality.
/// Stepping quality down is what turns "usually small" into "bounded".
const List<int> kThumbnailQualityLadder = [75, 60, 45];

/// Byte budget for the hero before base64 (which costs 4/3). ~200,000 encoded
/// characters — comfortably under `firestore.rules`' 900,000-char cap and
/// Firestore's 1 MiB document limit, and bounded by construction rather than by
/// how textured the photograph happened to be (BUG-015).
const int kMaxHeroBytes = 150000;

/// A profile photo: square, [kAvatarEdge] px, under the `avatars` bucket's
/// 200 KB limit (sb31 item 5).
const int kAvatarEdge = 512;
const int kMaxAvatarBytes = 190000;

/// [bytes] (already [normalizeImage]d, or any decodable image) cut to its
/// centre square, scaled to [kAvatarEdge] and re-encoded without EXIF.
/// Throws [FormatException] if it can't be decoded.
Uint8List makeAvatar(Uint8List bytes) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) throw const FormatException('Not a decodable image');
  final side = decoded.width < decoded.height ? decoded.width : decoded.height;
  var square = img.copyCrop(decoded,
      x: (decoded.width - side) ~/ 2,
      y: (decoded.height - side) ~/ 2,
      width: side,
      height: side);
  if (side > kAvatarEdge) {
    square = img.copyResize(square,
        width: kAvatarEdge, height: kAvatarEdge, interpolation: img.Interpolation.average);
  }
  square.exif = img.ExifData();
  Uint8List out = Uint8List(0);
  for (final quality in const [80, 65, 50, 35]) {
    out = img.encodeJpg(square, quality: quality);
    if (out.length <= kMaxAvatarBytes) break;
  }
  return out;
}

/// [makeAvatar] off the UI isolate, injectable for widget tests.
final avatarMakerProvider = Provider<Future<Uint8List> Function(Uint8List)>(
  (ref) => (bytes) => compute(makeAvatar, bytes),
);

/// Picks up to [limit] photos from the library in one go and yields each one
/// upload-ready as soon as it is prepared, one at a time so only one
/// full-size photo is decoded at once. Yields nothing if the person cancels.
Stream<Uint8List> pickAndPrepareMany(int limit) async* {
  if (limit <= 0) return;
  final picker = ImagePicker();
  // pickMultiImage refuses a limit below 2.
  final files = limit == 1
      ? [
          ?await picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: kPickEdge,
              maxHeight: kPickEdge),
        ]
      : await picker.pickMultiImage(
          limit: limit, maxWidth: kPickEdge, maxHeight: kPickEdge);
  for (final file in files.take(limit)) {
    // One photo that can't be read is left out, not the whole pick (M7).
    final Uint8List bytes;
    try {
      bytes = await compute(normalizeImage, await file.readAsBytes());
    } catch (e) {
      debugPrint('pick: a photo could not be read ($e)');
      continue;
    }
    yield bytes;
  }
}

/// The library multi-pick screens call; tests swap in fixtures.
final galleryPickProvider = Provider<Stream<Uint8List> Function(int limit)>(
  (ref) => pickAndPrepareMany,
);

/// The capture entry point screens actually call, injectable so widget tests
/// can drive capture flows without a platform camera.
final imageCaptureProvider = Provider<Future<Uint8List?> Function(ImageSource)>(
  (ref) => captureAndPrepare,
);

/// A gallery photo picked to scan, upload-ready, with where it was taken.
typedef ScanPhoto = ({Uint8List bytes, ScanPlace? place});

/// Picks a photo to scan from the library (ADR-0029): the same privacy-safe
/// bytes as [captureAndPrepare], plus [photoPlace] read from the original
/// first, the only moment the GPS is on the phone in reach.
Future<ScanPhoto?> pickScanPhoto() async {
  final raw = await captureImage(ImageSource.gallery);
  if (raw == null) return null;
  final place = photoPlace(raw);
  return (bytes: await compute(normalizeImage, raw), place: place);
}

/// The scan screen's gallery pick, injectable for widget tests (BUG-024).
final scanGalleryPickProvider = Provider<Future<ScanPhoto?> Function()>(
  (ref) => pickScanPhoto,
);

/// Captures (camera) or picks (gallery) a photo and returns upload-ready,
/// privacy-safe JPEG bytes, or null if the person cancelled.
///
/// Every byte array this returns has passed [normalizeImage] — there is no
/// path from a camera or gallery to the network that skips it.
Future<Uint8List?> captureAndPrepare(ImageSource source) async {
  final raw = await captureImage(source);
  if (raw == null) return null;
  // Off the UI isolate: a full-size phone photo takes seconds to decode in
  // pure Dart, and the screen froze for all of it.
  return compute(normalizeImage, raw);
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

/// Shrinks already-[normalizeImage]d bytes to the bounded hero thumbnail:
/// [kThumbnailEdge] px on the longest edge, encoded at the highest quality on
/// [kThumbnailQualityLadder] that fits [kMaxHeroBytes].
///
/// Returns null when even the lowest quality doesn't fit. A hero is a
/// convenience and a registration is not: the caller writes no hero at all
/// rather than write one that could fail the batch, and the dog's real photos
/// in Cloud Storage render the profile either way.
///
/// Takes normalized bytes rather than raw capture bytes so the EXIF strip has
/// already happened — the hero is stored in a *publicly readable* dog document,
/// so it must never be the one image in the app that carries metadata.
///
/// Throws [FormatException] if [normalized] isn't decodable.
///
/// With [frame], the thumbnail is the key photo's chosen frame (KeyFrame),
/// not the whole photo.
Uint8List? makeThumbnail(Uint8List normalized, {KeyFrame? frame}) =>
    _shrink(normalized,
        edge: kThumbnailEdge,
        ladder: kThumbnailQualityLadder,
        maxBytes: kMaxHeroBytes,
        frame: frame);

/// The map pin's thumbnail edge (ADR-0023): a 96 px picture next to a name,
/// small enough that a map query of 200 pins stays light.
const int kMapThumbEdge = 96;

/// 9,000 bytes is 12,000 base64 characters, `firestore.rules`' cap on a pin's
/// `thumb`.
const int kMaxMapThumbBytes = 9000;

/// Shrinks a photo to the map pin thumbnail: [kMapThumbEdge] px on the longest
/// edge, no metadata, at most [kMaxMapThumbBytes]. Null when it can't fit or
/// the bytes aren't an image; a pin without a picture is still a pin.
Uint8List? makeMapThumb(Uint8List bytes) {
  try {
    return _shrink(bytes,
        edge: kMapThumbEdge,
        ladder: const [70, 55, 40],
        maxBytes: kMaxMapThumbBytes);
  } catch (_) {
    // Not just FormatException: the image package throws RangeError and
    // friends on truncated or junk bytes. The thumbnail is optional.
    return null;
  }
}

Uint8List? _shrink(
  Uint8List normalized, {
  required int edge,
  required List<int> ladder,
  required int maxBytes,
  KeyFrame? frame,
}) {
  final decoded = img.decodeImage(normalized);
  if (decoded == null) {
    throw const FormatException('Not a decodable image');
  }

  var image = decoded;
  if (frame != null) {
    final w = image.width, h = image.height;
    final left = (frame.x * w).round().clamp(0, w - 1);
    final top = (frame.y * h).round().clamp(0, h - 1);
    image = img.copyCrop(
      image,
      x: left,
      y: top,
      width: (frame.w * w).round().clamp(1, w - left),
      height: (frame.h * h).round().clamp(1, h - top),
    );
  }
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > edge) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? edge : null,
      height: image.height > image.width ? edge : null,
      interpolation: img.Interpolation.average,
    );
  }
  image.exif = img.ExifData();

  for (final quality in ladder) {
    final encoded = Uint8List.fromList(img.encodeJpg(image, quality: quality));
    if (encoded.lengthInBytes <= maxBytes) return encoded;
  }
  return null;
}

/// Largest photo stored inline in a photo doc, in bytes. firestore.rules caps
/// `inlineData` at 900,000 base64 characters, which is 675,000 bytes; this
/// leaves headroom.
const int kMaxInlinePhotoBytes = 660000;

/// Returns [normalized] if it already fits [kMaxInlinePhotoBytes], otherwise a
/// re-encoded copy at lower quality and then a smaller edge, or null if none
/// fit. Input is already EXIF-free ([normalizeImage]); the output stays so.
Uint8List? fitForInline(Uint8List normalized) {
  if (normalized.lengthInBytes <= kMaxInlinePhotoBytes) return normalized;
  final decoded = img.decodeImage(normalized);
  if (decoded == null) {
    throw const FormatException('Not a decodable image');
  }
  decoded.exif = img.ExifData();
  for (final edge in const [kMaxImageEdge, 1024, 800]) {
    var image = decoded;
    final longest = image.width > image.height ? image.width : image.height;
    if (longest > edge) {
      image = img.copyResize(
        image,
        width: image.width >= image.height ? edge : null,
        height: image.height > image.width ? edge : null,
        interpolation: img.Interpolation.average,
      );
    }
    for (final quality in const [70, 60]) {
      final encoded = Uint8List.fromList(img.encodeJpg(image, quality: quality));
      if (encoded.lengthInBytes <= kMaxInlinePhotoBytes) return encoded;
    }
  }
  return null;
}
