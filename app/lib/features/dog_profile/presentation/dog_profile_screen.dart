import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/dog_photo.dart';
import '../../../data/dogs/dog.dart';
import '../../../data/dogs/dog_repository.dart';

/// Loads a single dog by id.
final dogByIdProvider = FutureProvider.family<Dog?, String>(
  (ref, id) => ref.watch(dogRepositoryProvider).getDog(id),
);

/// DOG PROFILE (S-08). A dog's public page — reached from the community list or
/// straight after registering.
class DogProfileScreen extends ConsumerWidget {
  const DogProfileScreen({super.key, required this.dogId});

  final String dogId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dog = ref.watch(dogByIdProvider(dogId));

    return Scaffold(
      appBar: AppBar(title: const Text('Dog profile')),
      body: dog.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text("Couldn't load this dog.")),
        data: (d) => d == null
            ? const Center(child: Text('This dog no longer exists.'))
            : _Profile(dog: d),
      ),
    );
  }
}

class _Profile extends StatelessWidget {
  const _Profile({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Center(
          child: DogPhoto(dog: dog, size: 220, borderRadius: 24),
        ),
        const SizedBox(height: 20),
        Text(dog.name, style: theme.textTheme.headlineMedium),
        const SizedBox(height: 16),
        _Facts(dog: dog),
        if (dog.notes != null && dog.notes!.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('Notes', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(dog.notes!, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts({required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context) {
    final rows = <(IconData, String, String)>[
      (Icons.wc, 'Sex', _cap(dog.sex)),
      (Icons.cake_outlined, 'Age', _cap(dog.ageBand)),
      (Icons.content_cut, 'Ear notch', _cap(dog.earNotch)),
      if (dog.areaLabel != null && dog.areaLabel!.isNotEmpty)
        (Icons.place_outlined, 'Area', dog.areaLabel!),
    ];
    return Column(
      children: [
        for (final (icon, label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Text(label, style: Theme.of(context).textTheme.bodyMedium),
                const Spacer(),
                Text(
                  value,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}
