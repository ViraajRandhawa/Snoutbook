import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/icons/phosphor_icons.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/snout_tokens.dart';
import '../../../core/widgets/heading.dart';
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
          guessText: breed.label == kMixedBreedLabel ||
                  !isKnownBreedLabel(breed.label)
              ? breedGuessText(breed.label)
              : null,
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
    this.guessText,
  });

  final BreedKnowledge entry;
  final bool confirmed;
  final bool generic;
  final String labelName;

  /// The unconfirmed heading when the label is no breed to look like.
  final String? guessText;

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.snout;
    final entry = widget.entry;

    // The heading names the breed *this dog was given*, never the entry that
    // happened to answer for it. A registrant who chose "Siberian Husky" for a
    // label we have no guide for must not find their dog headed "Mixed or
    // unknown" — that would be the app overruling them in their own words.
    final name = widget.generic ? widget.labelName : entry.name;
    final heading = widget.confirmed
        ? name
        : widget.guessText ?? 'Looks mostly $name';

    // A ledger-style section: a 1 pt ink rule on top, no fill. The dog's own
    // facts above it are the only accent on the screen.
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.ink, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: ReadApart(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Heading(Text(heading, style: theme.textTheme.headlineMedium)),
                    // Two independent caveats, and a dog can need both: an
                    // unconfirmed *guess*, and content that is generic rather
                    // than about this breed.
                    if (widget.generic) ...[
                      const SizedBox(height: 2),
                      Text(
                        'No guide for this breed yet. These tips apply to any '
                        'dog.',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: t.inkMuted),
                      ),
                    ],
                    if (!widget.confirmed) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Guessed from the photos. Breed estimates are rough, '
                        'especially for Indies.',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: t.inkMuted),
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
              icon: PhosphorIcons.checkCircle(),
              color: t.greenInk,
              title: 'Do',
              items: entry.approach,
            ),
          ],
          if (entry.avoid.isNotEmpty) ...[
            const SizedBox(height: AppSpace.m),
            _List(
              icon: PhosphorIcons.prohibit(),
              color: t.redPencil,
              title: 'Don’t',
              items: entry.avoid,
            ),
          ],

          if (_expanded) ...[
            if (entry.warningSigns.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: PhosphorIcons.warning(),
                color: t.redPencil,
                title: 'Back away if you see',
                items: entry.warningSigns,
              ),
            ],
            if (entry.safetyNotes.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: PhosphorIcons.shieldCheck(),
                color: t.ink,
                title: 'Safety',
                items: entry.safetyNotes,
              ),
            ],
            if (entry.traits.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              Heading(Text('TRAITS', style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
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
              Heading(Text('IN INDIA', style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
              const SizedBox(height: 6),
              Text(
                entry.indiaContext,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
            ],
            if (entry.funFacts.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              _List(
                icon: PhosphorIcons.sparkle(),
                color: t.ink,
                title: 'Did you know',
                items: entry.funFacts,
              ),
            ],
            if (entry.sources.isNotEmpty) ...[
              const SizedBox(height: AppSpace.m),
              Heading(Text('SOURCES', style: theme.textTheme.labelSmall?.copyWith(color: t.inkMuted))),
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
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: t.inkMuted, height: 1.35),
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
                    ? PhosphorIcons.caretUp()
                    : PhosphorIcons.caretDown(),
                size: 18,
              ),
              label: Text(_expanded ? 'Less' : 'Warning signs & safety'),
            ),
          ),
        ],
      )),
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
            Heading(Text(title.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(color: color))),
          ],
        ),
        const SizedBox(height: 6),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(left: 26, bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Text('•', style: theme.textTheme.bodyMedium)),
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
