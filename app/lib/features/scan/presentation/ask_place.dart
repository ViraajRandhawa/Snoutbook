import 'package:flutter/material.dart';

import '../../../core/location/scan_place.dart';
import '../../../data/map/map_pin.dart';
import '../../map/presentation/location_picker.dart';

/// Asks where a scanned dog was, when neither the phone nor the photo says
/// (ADR-0038): the full-screen map sheet, straight away. Null if the person
/// cancels.
Future<ScanPlace?> askScanPlace(BuildContext context) async {
  final picked = await showPlaceSheet(context,
      kind: DogKind.street, verb: 'was');
  final cell = picked?.cell;
  return cell == null ? null : ScanPlace.ofCell(cell);
}

/// The sheet [askScanPlace] opens, for the screenshot tour.
class AskPlaceScreen extends StatelessWidget {
  const AskPlaceScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const PlaceSheet(kind: DogKind.street, verb: 'was');
}
