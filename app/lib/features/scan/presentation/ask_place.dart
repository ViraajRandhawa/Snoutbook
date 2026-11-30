import 'package:flutter/material.dart';

import '../../../core/location/scan_place.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../data/map/map_pin.dart';
import '../../map/presentation/location_picker.dart';

/// Asks where a scanned dog was, when neither the phone nor the photo says
/// (ADR-0038). Null if the person skips it.
Future<ScanPlace?> askScanPlace(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push<ScanPlace>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const AskPlaceScreen(),
      ),
    );

class AskPlaceScreen extends StatefulWidget {
  const AskPlaceScreen({super.key});

  @override
  State<AskPlaceScreen> createState() => _AskPlaceScreenState();
}

class _AskPlaceScreenState extends State<AskPlaceScreen> {
  String? _cell;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    final text = Theme.of(context).textTheme;
    final cell = _cell;
    return Scaffold(
      appBar: AppBar(title: const Text('Where was this dog?')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpace.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Snoutbook shows the dogs that live near here. The exact '
                      'spot stays on your phone.',
                      style: text.bodyMedium?.copyWith(color: t.inkMuted),
                    ),
                    const SizedBox(height: AppSpace.m),
                    LocationPicker(
                      kind: DogKind.street,
                      verb: 'was',
                      onChanged: (p) => setState(() => _cell = p.cell),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    onPressed: cell == null
                        ? null
                        : () =>
                            Navigator.of(context).pop(ScanPlace.ofCell(cell)),
                    child: const Text('Use this place'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
