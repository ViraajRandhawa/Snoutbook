import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/breeds/breed_knowledge.dart';
import 'package:pawid/data/breeds/breed_labels.dart';
import 'package:pawid/data/dogs/dog.dart';
import 'package:pawid/features/dog_profile/presentation/breed_knowledge_block.dart';

import 'fakes/spoken.dart';

/// The knowledge block as rendered (F012-T7): what a person actually sees after
/// a scan lands them on a dog's profile.
///
/// Two things are asserted rather than eyeballed. **Ordering** — the DON'Ts and
/// the warning signs are the reason this block exists, so they must not sit
/// below the charm. And **voice** — a machine guess must read as a guess, and a
/// fallback entry must not impersonate breed-specific knowledge.

const _content = '''
{
  "version": "test-content",
  "universal": {
    "safetyNotes": ["Wash for 15 minutes and ask about rabies."],
    "warningSigns": ["A stiff, frozen body"],
    "sources": [{"title": "WHO", "url": "https://who.int"}]
  },
  "breeds": {
    "indie": {
      "name": "Indie (Indian Pariah Dog)",
      "summary": "India's own dog.",
      "traits": {"heatTolerance": "Excellent"},
      "approach": ["Let the dog notice you first"],
      "avoid": ["Reaching over the head"],
      "warningSigns": ["Barking that moves with you"],
      "safetyNotes": ["Territorial about their street"],
      "indiaContext": "The ear notch means sterilised.",
      "funFacts": ["One of the oldest dog lineages"],
      "sources": [{"title": "Wikipedia", "url": "https://en.wikipedia.org"}]
    },
    "mixed": {
      "name": "Mixed or unknown",
      "summary": "How to read any unfamiliar dog.",
      "traits": {},
      "approach": ["Let the dog come to you"],
      "avoid": ["Staring into the eyes"],
      "warningSigns": [],
      "safetyNotes": [],
      "indiaContext": "",
      "funFacts": [],
      "sources": [{"title": "ASPCA", "url": "https://aspcapro.org"}]
    }
  }
}
''';

Dog _dog({String? breedLabel, BreedEstimate? estimate}) => Dog(
      id: 'd1',
      name: 'Bruno',
      status: 'active',
      sex: 'male',
      ageBand: 'adult',
      earNotch: 'yes',
      collar: 'no',
      temperamentTags: const [],
      registeredBy: 'alice',
      breedLabel: breedLabel,
      breedEstimate: estimate,
    );

Widget _app(Dog dog) => ProviderScope(
      overrides: [
        breedKnowledgeProvider
            .overrideWith((ref) async => BreedKnowledgeBase.parse(_content)),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: BreedKnowledgeBlock(dog: dog)),
        ),
      ),
    );

void main() {
  testWidgets('the breed is a heading, read before the advice (sb52)',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();
    expect(headings(tester), ['Indie (Indian Pariah Dog)', 'DO', 'DON’T']);
    expect(spoken(tester).first, 'Indie (Indian Pariah Dog)');
    semantics.dispose();
  });

  testWidgets('a confirmed breed is stated plainly, not hedged', (tester) async {
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();

    expect(find.text('Indie (Indian Pariah Dog)'), findsOneWidget);
    expect(find.textContaining('Looks mostly'), findsNothing);
  });

  test('an unsure guess never reads as a breed', () {
    expect(breedGuessText('indie'), 'Looks mostly Indie (Indian Pariah)');
    for (final label in ['mixed', null, 'from_a_newer_build']) {
      expect(breedGuessText(label), 'Looks mixed, or hard to tell');
    }
  });

  testWidgets('an unsure estimate heads its block plainly', (tester) async {
    await tester.pumpWidget(_app(_dog(
      estimate: const BreedEstimate(
        top: [BreedGuess(label: 'mixed', confidence: 0.3)],
        indieOrMix: true,
        modelId: 'm',
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Looks mixed, or hard to tell'), findsOneWidget);
    expect(find.textContaining('Looks mostly'), findsNothing);
  });

  testWidgets('an AI estimate is hedged in the estimate voice', (tester) async {
    await tester.pumpWidget(_app(_dog(
      estimate: const BreedEstimate(
        top: [BreedGuess(label: 'indie', confidence: 0.6)],
        indieOrMix: true,
        modelId: 'm',
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.textContaining('Looks mostly'), findsOneWidget);
    expect(find.textContaining('Breed estimates are rough'), findsOneWidget);
  });

  testWidgets('the registrant’s answer outranks the AI estimate',
      (tester) async {
    await tester.pumpWidget(_app(_dog(
      breedLabel: 'mixed',
      estimate: const BreedEstimate(
        top: [BreedGuess(label: 'indie', confidence: 0.9)],
        indieOrMix: true,
        modelId: 'm',
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Mixed or unknown'), findsOneWidget);
    expect(find.textContaining('Indie'), findsNothing);
  });

  testWidgets('DOs and DON’Ts are visible without expanding anything',
      (tester) async {
    // The collapsed state is what most people will ever see. If the DON'Ts are
    // behind a tap, they are effectively not shipped.
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();

    expect(find.text('DO'), findsOneWidget);
    expect(find.text('DON’T'), findsOneWidget);
    expect(find.text('Let the dog notice you first'), findsOneWidget);
    expect(find.text('Reaching over the head'), findsOneWidget);
  });

  testWidgets('safety outranks charm in the expanded order', (tester) async {
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warning signs & safety'));
    await tester.pumpAndSettle();

    double y(Finder f) => tester.getTopLeft(f).dy;

    expect(y(find.text('DON’T')), lessThan(y(find.text('BACK AWAY IF YOU SEE'))));
    expect(
      y(find.text('BACK AWAY IF YOU SEE')),
      lessThan(y(find.text('SAFETY'))),
    );
    // Editorial rule 1, as a layout assertion: fun facts come last.
    expect(y(find.text('SAFETY')), lessThan(y(find.text('DID YOU KNOW'))));
  });

  testWidgets('universal and breed-specific warnings both render',
      (tester) async {
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warning signs & safety'));
    await tester.pumpAndSettle();

    expect(find.text('A stiff, frozen body'), findsOneWidget);
    expect(find.text('Barking that moves with you'), findsOneWidget);
    expect(find.textContaining('rabies'), findsOneWidget);
  });

  testWidgets('sources are shown to the reader, not just recorded',
      (tester) async {
    await tester.pumpWidget(_app(_dog(breedLabel: 'indie')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warning signs & safety'));
    await tester.pumpAndSettle();

    expect(find.text('SOURCES'), findsOneWidget);
    expect(find.textContaining('en.wikipedia.org'), findsOneWidget);
    expect(find.textContaining('who.int'), findsOneWidget);
  });

  testWidgets('a label with no entry falls back and says it is generic',
      (tester) async {
    await tester.pumpWidget(_app(_dog(breedLabel: 'siberian-husky')));
    await tester.pumpAndSettle();

    // The fallback content renders...
    expect(find.text('Let the dog come to you'), findsOneWidget);
    // ...it says out loud that it is generic...
    expect(find.textContaining('No guide for this breed yet'),
        findsOneWidget);
    // ...and the heading still names the breed the registrant chose, rather
    // than renaming their dog after whichever entry answered.
    expect(find.text('Siberian Husky'), findsOneWidget);
    expect(find.text('Mixed or unknown'), findsNothing);
  });

  testWidgets('a dog with no breed at all renders nothing', (tester) async {
    await tester.pumpWidget(_app(_dog()));
    await tester.pumpAndSettle();

    expect(find.text('DO'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });
}
