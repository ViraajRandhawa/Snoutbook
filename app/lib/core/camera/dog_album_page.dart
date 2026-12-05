import 'package:flutter/material.dart';

import 'camera_shot.dart';

/// The Add Dog opener (spec 3.3, Vortex's pick B): title "New dog", a grid
/// whose first tile is the live camera and the rest the library's recent photos
/// with a dog in them. Selected photos carry their order; Next at
/// [kMinDogPhotos].
///
/// SKELETON: the API is final; the body lands in the next commits on r8/a.
class DogAlbumPage extends StatefulWidget {
  const DogAlbumPage({
    required this.onNext,
    required this.onCancel,
    this.initial = const [],
    this.onChanged,
    super.key,
  });

  final List<CameraShot> initial;

  /// Next, with the selection in display order (`[0]` = KEY). The camera's own
  /// Next (from the live tile) lands here too, without a second tap.
  final ValueChanged<List<CameraShot>> onNext;
  final VoidCallback onCancel;

  /// After every add or remove (early upload, ADR-0045).
  final ValueChanged<List<CameraShot>>? onChanged;

  @override
  State<DogAlbumPage> createState() => _DogAlbumPageState();
}

class _DogAlbumPageState extends State<DogAlbumPage> {
  @override
  Widget build(BuildContext context) => const Scaffold();
}
