import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../data/dogs/dog.dart';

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
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(borderRadius ?? 16);

    Widget child;
    final encoded = dog.photoBase64;
    if (encoded != null && encoded.isNotEmpty) {
      final Uint8List bytes = base64Decode(encoded);
      child = Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
    } else {
      child = ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Icon(Icons.pets, size: (size ?? 96) * 0.5, color: scheme.outline),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(width: size, height: size, child: child),
    );
  }
}
