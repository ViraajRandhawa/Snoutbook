import 'package:flutter/material.dart';

import 'camera_shot.dart';

/// Which job the camera is doing.
enum CameraMode {
  /// One photo, handed to [SnoutCamera.onCaptured] at the shutter.
  scan,

  /// Up to [kMaxDogPhotos] photos in a filmstrip, handed out on Next.
  add,
}

/// The one camera (spec 3.1, R3), used by Scan and Add Dog.
///
/// SKELETON: the API is final; the body lands in the next commits on r8/a.
class SnoutCamera extends StatefulWidget {
  const SnoutCamera({
    required this.mode,
    this.initial = const [],
    this.onCaptured,
    this.onPickGallery,
    this.onNext,
    this.onCancel,
    this.onChanged,
    this.confirmDiscard = true,
    super.key,
  });

  final CameraMode mode;

  /// Add mode: photos already in the strip.
  final List<CameraShot> initial;

  /// Scan mode: the shutter's photo.
  final ValueChanged<CameraShot>? onCaptured;

  /// Scan mode: the gallery thumbnail was tapped (the caller picks one photo).
  final VoidCallback? onPickGallery;

  /// Add mode: Next, with the strip in display order (`[0]` = KEY).
  final ValueChanged<List<CameraShot>>? onNext;

  /// Add mode: X.
  final VoidCallback? onCancel;

  /// Add mode: after every add, remove or re-order.
  final ValueChanged<List<CameraShot>>? onChanged;

  /// Add mode: ask "Discard this dog?" when X would lose photos it was not
  /// given.
  final bool confirmDiscard;

  @override
  State<SnoutCamera> createState() => _SnoutCameraState();
}

class _SnoutCameraState extends State<SnoutCamera> {
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}
