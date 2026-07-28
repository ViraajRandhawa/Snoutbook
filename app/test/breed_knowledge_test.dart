import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/breeds/breed_knowledge.dart';
import 'package:pawid/data/breeds/breed_labels.dart';

/// The content validator (F012-T7 / F012-T6). The editorial rules in
/// docs/03-ai/breed-knowledge-base.md have **S1-bug force** — a sentence that
/// certifies a dog is safe, or an entry missing the rabies first-aid line, is a
/// physical-safety defect, not a typo. So they are asserted here rather than
/// left to review, and they run in the standard gate on every change.

late final BreedKnowledgeBase base;

void main() {
  setUpAll(() {
    // Read from disk, not rootBundle: this asserts on the *shipped file*, so a
    // bad edit fails the gate whether or not any widget renders it.
    base = BreedKnowledgeBase.parse(
      File('assets/breeds/breed_knowledge.json').readAsStringSync(),
    );
  });

  test('the two load-bearing entries exist', () {
    // `indie` is the flagship (most dogs this app meets); `mixed` is the
    // fallback everything else resolves to.
    expect(base.hasOwnEntry('indie'), isTrue);
    expect(base.hasOwnEntry(kMixedBreedLabel), isTrue);
  });

  test('every label in the display space resolves to content (AC3)', () {
    // No label may render an empty panel — including ones with no entry of
    // their own, which must land on `mixed`.
    for (final label in kBreedDisplayNames.keys) {
      final entry = base.forLabel(label);
      expect(entry, isNotNull, reason: '$label resolved to nothing');
      expect(entry!.approach, isNotEmpty, reason: '$label has no DOs');
      expect(entry.avoid, isNotEmpty, reason: '$label has no DON’Ts');
    }
  });

  test('a label from a future label-space revision falls back to mixed', () {
    final entry = base.forLabel('some-breed-invented-next-year');

    expect(entry, isNotNull);
    expect(entry!.label, kMixedBreedLabel);
  });

  test('a null label falls back rather than throwing', () {
    expect(base.forLabel(null), isNotNull);
  });

  test('editorial rule 3: every entry carries the rabies first-aid line', () {
    for (final label in base.labels) {
      final notes = base.forLabel(label)!.safetyNotes.join(' ').toLowerCase();
      expect(notes, contains('15 minutes'),
          reason: '$label is missing the wound-washing duration');
      expect(notes, contains('rabies'),
          reason: '$label is missing the rabies line');
    }
  });

  test('editorial rule 2: no entry ever certifies that a dog is safe', () {
    // The forbidden-phrase check. Advice describes how to *reduce* risk; it
    // never promises an outcome, because no page can know this dog.
    const forbidden = [
      'is safe',
      'are safe',
      'won’t bite',
      "won't bite",
      'will not bite',
      'never bites',
      'perfectly safe',
      'completely safe',
      'harmless',
      'guaranteed',
    ];

    for (final label in base.labels) {
      final entry = base.forLabel(label)!;
      final text = [
        entry.summary,
        entry.indiaContext,
        ...entry.approach,
        ...entry.avoid,
        ...entry.warningSigns,
        ...entry.safetyNotes,
        ...entry.funFacts,
      ].join(' ').toLowerCase();

      for (final phrase in forbidden) {
        expect(text.contains(phrase), isFalse,
            reason: '$label contains the forbidden phrase "$phrase"');
      }
    }
  });

  test('editorial rule 6: every entry cites at least two sources', () {
    for (final label in base.labels) {
      final sources = base.forLabel(label)!.sources;
      expect(sources.length, greaterThanOrEqualTo(2),
          reason: '$label cites too few sources');
      for (final source in sources) {
        expect(source.url, startsWith('https://'),
            reason: '$label has a source that is not a resolvable https URL');
        expect(source.title, isNotEmpty);
      }
    }
  });

  test('universal safety content is merged into every entry, not repeated', () {
    // Structural guarantee rather than a per-file check: an author cannot omit
    // the standing lines, because they were never theirs to write.
    final indie = base.forLabel('indie')!;
    final lab = base.forLabel('labrador-retriever')!;

    const sleeping = 'Never disturb a dog that is sleeping';
    expect(indie.safetyNotes.any((n) => n.contains(sleeping)), isTrue);
    expect(lab.safetyNotes.any((n) => n.contains(sleeping)), isTrue);

    // And the universal warning signs lead, with breed additions after.
    expect(indie.warningSigns.first, contains('stiff'));
    expect(indie.warningSigns.length,
        greaterThan(lab.warningSigns.length - 1)); // indie adds one of its own
  });

  test('the india context an Indie needs is actually present', () {
    // The single most useful fact about a community dog in India, per F-012:
    // what the ear notch means. If this ever goes missing the flagship entry
    // has lost its reason to be the flagship.
    final indie = base.forLabel('indie')!;

    expect(indie.indiaContext.toLowerCase(), contains('notch'));
    expect(indie.indiaContext.toLowerCase(), contains('sterilised'));
  });

  test('trait keys are humanized for display, not raw camelCase', () {
    final indie = base.forLabel('indie')!;

    expect(indie.traits.keys, contains('Heat tolerance'));
    expect(indie.traits.keys, isNot(contains('heatTolerance')));
  });

  test('content declares which label-space revision it was written against', () {
    // A mapping change that renames or retires labels must be visible as a
    // mismatch here rather than as a silently-empty panel in the field.
    final raw = File('assets/breeds/breed_knowledge.json').readAsStringSync();

    expect(raw, contains('breedmap-2026-07-a'));
    expect(base.version, isNotEmpty);
  });
}
