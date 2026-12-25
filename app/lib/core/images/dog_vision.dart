import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The on-device dog check (ADR-0025): Apple Vision looks at a normalized photo
/// before anything is sent, so a photo with no usable dog gets its answer at once,
/// and a registered photo gets a starting face point for its key-photo frame.
///
/// The Swift side (`ios/Runner/DogVision.swift`) only measures: every dog box
/// Vision sees, the blur of each, and face points from body pose. Every decision
/// is made here, in Dart, with the AI service's own thresholds, so it can be
/// tested without a phone. Anywhere Vision isn't there (Android, the web, a
/// Vision error, a timeout) the answer is [DogVerdict.unavailable] and callers
/// behave exactly as before ADR-0025.

// The AI service's stage-1 gate, mirrored (ai-service/app/config.py). A test in
// ai-service/tests/test_client_gate_mirror.py fails if these drift apart.
const double kGateMinBboxArea = 0.10;
const double kCropPadFraction = 0.10;
const double kSharpnessVarFullScale = 20.0;
const double kGateMinSharpness = 0.15;

/// Vision's own confidence scale, not the server detector's: below this a `Dog`
/// label is treated as no dog. Kept low on purpose, because a phone-side miss is
/// an instant false "no dog" (the result screen still offers "check it anyway").
const double kVisionMinDogConfidence = 0.3;

/// How long the app waits for Vision before carrying on as if it weren't there.
const Duration kDogVisionTimeout = Duration(seconds: 2);

enum DogVerdict { dog, noDog, tooSmall, tooBlurry, unavailable }

/// Where a [FacePoint] came from, best first. `box` is an estimate from the dog
/// box (iOS 15–16, or no face joint found), not a detected feature.
enum FacePointSource { nose, eyes, ears, box }

/// A dog box as fractions of the photo: top-left origin, all values in [0,1].
@immutable
class DogBox {
  const DogBox({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.confidence,
  });

  final double x;
  final double y;
  final double w;
  final double h;

  /// Vision's confidence for the `Dog` label.
  final double confidence;

  double get area => w * h;

  bool contains(double px, double py) =>
      px >= x && px <= x + w && py >= y && py <= y + h;

  @override
  bool operator ==(Object other) =>
      other is DogBox &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h &&
      other.confidence == confidence;

  @override
  int get hashCode => Object.hash(x, y, w, h, confidence);

  @override
  String toString() => 'DogBox($x, $y, $w, $h, conf $confidence)';
}

/// The dog's face as a point in the photo: fractions, top-left origin, in the
/// pixels of the normalized photo (which is the photo as stored and shown).
@immutable
class FacePoint {
  const FacePoint({required this.x, required this.y, required this.source});

  final double x;
  final double y;
  final FacePointSource source;

  @override
  bool operator ==(Object other) =>
      other is FacePoint && other.x == x && other.y == y && other.source == source;

  @override
  int get hashCode => Object.hash(x, y, source);

  @override
  String toString() => 'FacePoint($x, $y, ${source.name})';
}

/// What the phone concluded about one photo.
@immutable
class DogCheck {
  const DogCheck({required this.verdict, this.box, this.face, this.sharpness});

  const DogCheck.unavailable()
      : verdict = DogVerdict.unavailable,
        box = null,
        face = null,
        sharpness = null;

  final DogVerdict verdict;

  /// The primary dog (the server's rule: highest confidence × area). Null for
  /// [DogVerdict.noDog] and [DogVerdict.unavailable].
  final DogBox? box;

  /// Set whenever [box] is: a detected face, or an estimate from the box.
  final FacePoint? face;

  /// The server's sharpness number for the primary dog, in [0,1].
  final double? sharpness;

  /// The phone answered for itself: no dog, too small or too blurry.
  bool get isRejection =>
      verdict == DogVerdict.noDog ||
      verdict == DogVerdict.tooSmall ||
      verdict == DogVerdict.tooBlurry;

  @override
  String toString() => 'DogCheck(${verdict.name}, $box, $face, sharpness $sharpness)';
}

abstract interface class DogVision {
  /// Checks a photo that has already been through `normalizeImage`. Never throws.
  Future<DogCheck> check(Uint8List normalizedJpeg);
}

/// The real one: a method channel to `ios/Runner/DogVision.swift`.
class ChannelDogVision implements DogVision {
  const ChannelDogVision();

  static const MethodChannel channel = MethodChannel('snoutbook/dog_vision');

  @override
  Future<DogCheck> check(Uint8List normalizedJpeg) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const DogCheck.unavailable();
    }
    try {
      final raw = await channel.invokeMapMethod<String, Object?>(
        'inspect',
        <String, Object?>{'jpeg': normalizedJpeg, 'pad': kCropPadFraction},
      ).timeout(kDogVisionTimeout);
      return evaluateVision(raw);
    } on PlatformException {
      return const DogCheck.unavailable();
    } on MissingPluginException {
      return const DogCheck.unavailable();
    } on TimeoutException {
      return const DogCheck.unavailable();
    }
  }
}

/// For widget tests: answers [result] for every photo and records the calls.
class FakeDogVision implements DogVision {
  FakeDogVision([this.result = const DogCheck.unavailable()]);

  DogCheck result;
  final List<Uint8List> calls = <Uint8List>[];

  @override
  Future<DogCheck> check(Uint8List normalizedJpeg) async {
    calls.add(normalizedJpeg);
    return result;
  }
}

final dogVisionProvider = Provider<DogVision>((ref) => const ChannelDogVision());

/// Turns the Swift side's measurements into a verdict (pure; the whole policy).
///
/// Expected shape: `{available: true, dogs: [{x, y, w, h, confidence, lapVar}],
/// faces: [{x, y, source}]}`, all coordinates fractions with a top-left origin,
/// `lapVar` the raw Laplacian variance of that dog's padded box. Anything
/// malformed is skipped; a malformed whole answer is [DogVerdict.unavailable].
DogCheck evaluateVision(Map<String, Object?>? raw) {
  if (raw == null || raw['available'] != true) return const DogCheck.unavailable();
  final dogsRaw = raw['dogs'];
  if (dogsRaw is! List<Object?>) return const DogCheck.unavailable();

  final dogs = <({DogBox box, double lapVar})>[];
  for (final d in dogsRaw) {
    if (d is! Map<Object?, Object?>) continue;
    final x = _unit(d['x']), y = _unit(d['y']), w = _unit(d['w']), h = _unit(d['h']);
    final c = _unit(d['confidence']);
    final lap = _num(d['lapVar']);
    if (x == null || y == null || w == null || h == null || c == null || lap == null) continue;
    if (w <= 0 || h <= 0 || c < kVisionMinDogConfidence) continue;
    dogs.add((box: DogBox(x: x, y: y, w: w, h: h, confidence: c), lapVar: lap));
  }
  if (dogs.isEmpty) return const DogCheck(verdict: DogVerdict.noDog);

  // The server's primary-dog rule (identification-pipeline.md, stage 1).
  var primary = dogs.first;
  for (final d in dogs.skip(1)) {
    if (d.box.confidence * d.box.area > primary.box.confidence * primary.box.area) primary = d;
  }
  final box = primary.box;
  final face = _faceFor(box, raw['faces']);
  final sharpness = (primary.lapVar / kSharpnessVarFullScale).clamp(0.0, 1.0);

  final DogVerdict verdict;
  if (box.area < kGateMinBboxArea) {
    verdict = DogVerdict.tooSmall;
  } else if (sharpness < kGateMinSharpness) {
    verdict = DogVerdict.tooBlurry;
  } else {
    verdict = DogVerdict.dog;
  }
  return DogCheck(verdict: verdict, box: box, face: face, sharpness: sharpness);
}

/// The best detected face inside [box], else an estimate: the box's horizontal
/// centre, 30% down from its top (dogs are mostly photographed head-up).
FacePoint _faceFor(DogBox box, Object? facesRaw) {
  FacePoint? best;
  if (facesRaw is List<Object?>) {
    for (final f in facesRaw) {
      if (f is! Map<Object?, Object?>) continue;
      final x = _unit(f['x']), y = _unit(f['y']);
      final source = FacePointSource.values.asNameMap()[f['source']];
      if (x == null || y == null || source == null || source == FacePointSource.box) continue;
      if (!box.contains(x, y)) continue;
      if (best == null || source.index < best.source.index) {
        best = FacePoint(x: x, y: y, source: source);
      }
    }
  }
  return best ??
      FacePoint(x: box.x + box.w / 2, y: box.y + box.h * 0.3, source: FacePointSource.box);
}

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

double? _unit(Object? v) {
  final n = _num(v);
  return n == null || n < 0 || n > 1 ? null : n;
}

/// The largest dog in one live frame: its share of the frame (0 when there is
/// none) and where its middle is, 0 to 1 from the left and from the top. The
/// middle of the picture when that isn't known (a phone held sideways).
typedef LiveDog = ({double area, double x, double y});

/// The live chip's reading of one preview frame (Swift method `frame`): the
/// largest dog box's share of the frame, 0 when there is no dog, or null when
/// Vision wasn't there for this frame (so the chip neither turns on nor off).
///
/// Expected shape: `{available: true, dogs: [{area, confidence, x?, y?}], ms}`. A dog
/// below [kVisionMinDogConfidence] doesn't count, as for a photo.
double? liveDogArea(Map<String, Object?>? raw) => liveDog(raw)?.area;

/// The same dog, with where it is.
LiveDog? liveDog(Map<String, Object?>? raw) {
  if (raw == null || raw['available'] != true) return null;
  final dogs = raw['dogs'];
  if (dogs is! List<Object?>) return null;
  LiveDog largest = (area: 0, x: 0.5, y: 0.5);
  for (final d in dogs) {
    if (d is! Map<Object?, Object?>) continue;
    final area = _unit(d['area']), c = _unit(d['confidence']);
    if (area == null || c == null || c < kVisionMinDogConfidence) continue;
    if (area > largest.area) {
      largest = (area: area, x: _unit(d['x']) ?? 0.5, y: _unit(d['y']) ?? 0.5);
    }
  }
  return largest;
}
