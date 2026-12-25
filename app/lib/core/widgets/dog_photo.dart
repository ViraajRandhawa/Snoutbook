import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../icons/phosphor_icons.dart';

import '../../data/dogs/dog.dart';
import '../theme/snout_tokens.dart';

/// Renders a dog's photo from the beta's inline base64 (see TD-BETA-PHOTO), with
/// a friendly placeholder when there is no photo. Reusable across the list,
/// profile, and scan-result screens.
class DogPhoto extends StatelessWidget {
  const DogPhoto({super.key, required this.dog, this.size, this.borderRadius});

  final Dog dog;
  final double? size;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final t = context.snout;
    // Photos are 2 pt squares (DESIGN-notebook.md, Shape).
    final radius = BorderRadius.circular(borderRadius ?? 2);

    Widget child;
    final encoded = dog.photoBase64;
    if (encoded != null && encoded.isNotEmpty) {
      final Uint8List bytes = base64Decode(encoded);
      // Decoded at the size it shows, not the photo's full size (spec G13).
      final px = ((size ?? 400) * MediaQuery.devicePixelRatioOf(context)).round();
      // Whoever shows it names it: a nameless picture would turn the button
      // around it into a picture for TalkBack.
      child = Image.memory(bytes,
          excludeFromSemantics: true,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: px);
    } else {
      child = ColoredBox(
        color: t.skeleton,
        child: Icon(PhosphorIcons.dog(),
            size: (size ?? 96) * 0.5, color: t.inkMuted),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}
