import 'package:flutter/cupertino.dart';

import 'camera_shot.dart';
import 'snout_camera.dart';

/// The Add Dog camera, full screen (spec 3.1, add mode): live preview, the
/// filmstrip, Next at [kMinDogPhotos]. Used for the details form's "+" tile,
/// the album page's live tile and Scan's "New dog".
///
/// The list it hands out is in display order and `[0]` is the KEY photo.
class DogCameraPage extends StatelessWidget {
  const DogCameraPage({
    required this.onNext,
    required this.onCancel,
    this.initial = const [],
    this.onChanged,
    this.confirmDiscard = true,
    this.cancelLabel = CameraWords.cancel,
    super.key,
  });

  /// Photos already in the strip (a scan's photo, the album's picks).
  final List<CameraShot> initial;

  /// Next was tapped with at least [kMinDogPhotos] photos.
  final ValueChanged<List<CameraShot>> onNext;

  /// X was tapped (after "Discard this dog?" when there was something to lose).
  final VoidCallback onCancel;

  /// After every add, remove or re-order (early upload, ADR-0045).
  final ValueChanged<List<CameraShot>>? onChanged;

  /// Ask "Discard this dog?" when X would lose photos it was not given.
  final bool confirmDiscard;

  /// The words on X.
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    return SnoutCamera(
      mode: CameraMode.add,
      initial: initial,
      onNext: onNext,
      onCancel: onCancel,
      onChanged: onChanged,
      confirmDiscard: confirmDiscard,
      cancelLabel: cancelLabel,
    );
  }
}

/// What the camera over a page hands back: its photos, and whether Next
/// was tapped (false: Back, or swiped away).
typedef DogCameraResult = ({List<CameraShot> shots, bool next});

/// Pushes [DogCameraPage] full screen over everything (no tab bar), over the
/// album or Details. Leaving it (Back, a swipe) keeps the photos taken: they
/// go back to the page under it, nothing is discarded and nothing asks. A
/// new user with one photo used to take Cancel there, confirm "Discard",
/// and lose the photo, again and again (12-16).
Future<DogCameraResult> openDogCamera(
  BuildContext context, {
  List<CameraShot> initial = const [],
  ValueChanged<List<CameraShot>>? onChanged,
}) async {
  var latest = initial;
  final next =
      await Navigator.of(context, rootNavigator: true).push<List<CameraShot>>(
    CupertinoPageRoute(
      fullscreenDialog: true,
      builder: (context) => DogCameraPage(
        initial: initial,
        confirmDiscard: false,
        cancelLabel: CameraWords.back,
        onChanged: (shots) {
          latest = shots;
          onChanged?.call(shots);
        },
        onNext: (shots) => Navigator.of(context).pop(shots),
        onCancel: () => Navigator.of(context).pop(),
      ),
    ),
  );
  return (shots: next ?? latest, next: next != null);
}
