import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/breeds/breed_knowledge.dart';
import '../../../data/breeds/breed_labels.dart';
import '../../../data/dogs/dog.dart';

/// The knowledge block on a dog's profile (F-012, S-08): what kind of dog this
/// probably is, and how to be around one.
///
/// This is the payoff of a scan — the moment a stranger's phone turns "some dog
/// on the street" into someone they know how to greet. The ordering is
/// normative, not stylistic (breed-knowledge-base.md editorial rule 1):
///
///   header → DOs → DON'Ts → warning signs → safety notes → India → fun facts
///
/// Safety outranks charm all the way down, and the collapsed state still shows
/// the DON'Ts, because the section someone skips is the one that matters.
class BreedKnowledgeBlock extends ConsumerWidget {
  const BreedKnowledgeBlock({super.key, required this.dog});

  final Dog dog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final breed = dog.breed;
    if (breed == null) return const SizedBox.shrink();

    final knowledge = ref.watch(breedKnowledgeProvider);
    return knowledge.maybeWhen(
      // A failed asset load is silence, not an error card: the profile is still
      // worth reading, and there is nothing the reader could do about it.
      orElse: () => const SizedBox.shrink(),
      data: (base) {
        final entry = base.forLabel(breed.label);
        if (entry == null) return const SizedBox.shrink();
        return _Block(
          entry: entry,
          // "Looks mostly…" for a machine guess; a plain name once the
          // registrant has confirmed it (editorial rule 4).
          confirmed: breed.confirmed,
          // When the label fell through to `mixed`, say so — otherwise generic
          // street-dog advice reads as a specific claim about this dog.
          generic: !base.hasOwnEntry(breed.label),
          labelName: breedDisplayName(breed.label),
        );
      },
    );
  }
}

class _Block extends StatefulWidget {
  const _Block({
    required this.entry,
    required this.confirmed,
    required this.generic,
    required this.labelName,
  });

  final BreedKnowledge entry;
  final bool confirmed;
  final bool generic;
  final String labelName;

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;

    // The heading names the breed *this dog was given*, never the entry that
    // happened to answer for it. A registrant who chose "Siberian Husky" for a
    // label we have no guide for must not find their dog headed "Mixed or
    // unknown" — that would be the app overruling them in their own words.
    final name = widget.generic ? widget.labelName : entry.name;
    final heading = widget.confirmed ? name : 'Looks mostly $name';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.honeySoft,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('🐶', style: TextStyle(fontSize: 20)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(heading, style: theme.textTheme.titleMedium),
                    // Two independent caveats, and a dog can need both: an
                    // unconfirmed *guess*, and content that is generic rather
                    // than about this breed.
                    if (widget.generic) ...[
                      const SizedBox(height: 2),
                      Text(
                        'We don’t have a guide for this one yet — here’s how '
                        'to read any dog you don’t know.',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: AppColors.mocha),
                      ),
                    ],
                    if (!widget.confirmed) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Our best guess from the photos. Breed estimates are '
                        'rough, especially for Indies.',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: AppColors.mocha),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (entry.summary.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              entry.summary,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ],

          // --- DOs and DON'Ts: always visible, never behind the toggle ------
          if (entry.approach.isNotEmpty) ...[
            const SizedBox(height: AppSpace.m),
            _List(
              icon: Icons.check_circle_outline,
              color: AppColors.clover,
              title: 'Do',
              items: entry.approach,
            ),
          ],
          if (entry.avoid.isNotEmpty) ...[
            const SizedBox(height: AppSpace.m),
            _List(
              icon: Icons.do_not_disturb_on_outlined,
              color: theme.colorScheme.error,
              title: 'Don’t',
              items: entry.avoid,
            ),
          ],

          if (_expanded) ...[
            if (entry.warningSigns.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: Icons.warning_amber_rounded,
                color: theme.colorScheme.error,
                title: 'Back away if you see',
                items: entry.warningSigns,
              ),
            ],
            if (entry.safetyNotes.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: Icons.health_and_safety_outlined,
                color: AppColors.cocoa,
                title: 'Safety',
                items: entry.safetyNotes,
              ),
            ],
            if (entry.traits.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              Text('Typically', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final trait in entry.traits.entries)
                    Chip(
                      label: Text('${trait.key}: ${trait.value}'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            if (entry.indiaContext.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              Text('In India', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Text(
                entry.indiaContext,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
            ],
            if (entry.funFacts.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: Icons.auto_awesome_outlined,
                color: AppColors.cocoa,
                title: 'Did you know',
                items: entry.funFacts,
              ),
            ],
            if (entry.sources.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              Text('Where this comes from', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              // Shown, not just recorded: advice about behaving around an
              // animal that can hurt you should be checkable by whoever is
              // being asked to follow it. Selectable text rather than a tap-to-
              // open link — opening a URL needs `url_launcher`, and a new
              // plugin (plus its iOS/Android config) is a bigger commitment
              // than this one affordance is worth (dependencies.md).
              for (final source in entry.sources)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: SelectableText(
                    '${source.title}\n${source.url}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.mocha, height: 1.35),
                  ),
                ),
            ],
          ],

          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
              ),
              label: Text(_expanded ? 'Less' : 'Warning signs & safety'),
            ),
          ),
        ],
      ),
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.icon,
    required this.color,
    required this.title,
    required this.items,
  });

  final IconData icon;
  final Color color;
  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Text(title, style: theme.textTheme.labelLarge?.copyWith(color: color)),
          ],
        ),
        const SizedBox(height: 6),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(left: 26, bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•', style: theme.textTheme.bodyMedium),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
