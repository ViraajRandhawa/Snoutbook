import 'package:flutter/material.dart';

import '../../../core/theme/snout_tokens.dart';
import 'map_style.dart';

/// OpenStreetMap's licence asks for this wherever the map is shown: the dog
/// map and the location picker.
class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    return ColoredBox(
      color: t.paper.withValues(alpha: 0.85),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        // Small print: it grows a little, and wraps.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Text(
            kMapAttribution,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: t.inkMuted, fontSize: 10),
          ),
        ),
      ),
    );
  }
}
