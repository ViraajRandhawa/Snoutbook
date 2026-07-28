import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'breed_labels.dart';

/// Curated breed knowledge — the "how to be around this kind of dog" content
/// rendered on a dog's profile after a scan (F-012, [ADR-0011]).
///
/// **Curated, not generated, and not fetched at runtime.** The facts here were
/// researched against reputable sources — WHO on rabies first aid, ASPCA on
/// canine body language, the Government of India's Animal Birth Control Rules,
/// peer-reviewed work on brachycephalic heat risk — and then *written down and
/// reviewed*, with every source URL carried into the entry and shown to the
/// reader. A hallucinated or mis-scraped sentence about approaching an
/// unfamiliar street dog is a physical-safety defect, which is exactly why
/// ADR-0011 keeps generation and live retrieval out of this path. Shipping the
/// content as an asset also means it works with no network, no latency and no
/// per-view cost — on a phone standing in front of a dog.
///
/// The asset is the canonical copy. F012-T3's Firestore seed script will read
/// *this* file rather than a second one, so there is never a version of the
/// safety content that only one of them has.
class BreedKnowledge {
  const BreedKnowledge({
    required this.label,
    required this.name,
    required this.aliases,
    required this.summary,
    required this.traits,
    required this.approach,
    required this.avoid,
    required this.warningSigns,
    required this.safetyNotes,
    required this.indiaContext,
    required this.funFacts,
    required this.sources,
  });

  /// The display-space slug this entry is keyed on.
  final String label;
  final String name;
  final List<String> aliases;
  final String summary;

  /// Ordered display pairs (label → value), e.g. "Heat tolerance" → "Excellent".
  final Map<String, String> traits;

  /// The DOs.
  final List<String> approach;

  /// The DON'Ts.
  final List<String> avoid;

  /// "Stop and give the dog room" signals — universal ones first, then any the
  /// breed adds.
  final List<String> warningSigns;
  final List<String> safetyNotes;
  final String indiaContext;
  final List<String> funFacts;
  final List<BreedSource> sources;
}

/// Where a claim came from. Shown in the UI, not just recorded here — content
/// that tells someone how to behave around an animal that can hurt them should
/// be checkable by the person taking the advice.
class BreedSource {
  const BreedSource({required this.title, required this.url});

  final String title;
  final String url;
}

/// Parsed content, keyed by display label. Built once per app run.
class BreedKnowledgeBase {
  const BreedKnowledgeBase(this._entries, this.version);

  final Map<String, BreedKnowledge> _entries;
  final String version;

  /// The entry for [label], falling back to `mixed` — the fallback rule from
  /// breed-knowledge-base.md. An unmapped or unknown label must render "how to
  /// read any unfamiliar dog", never an empty panel and never a raw slug.
  ///
  /// Null only if the content itself is missing its own fallback entry, which
  /// [assertComplete] exists to catch in tests rather than in the field.
  BreedKnowledge? forLabel(String? label) =>
      _entries[label] ?? _entries[kMixedBreedLabel];

  /// True when this label has content of its own rather than borrowing the
  /// fallback — lets the UI avoid claiming specificity it doesn't have.
  bool hasOwnEntry(String? label) => label != null && _entries.containsKey(label);

  Iterable<String> get labels => _entries.keys;

  static BreedKnowledgeBase parse(String jsonSource) {
    final root = jsonDecode(jsonSource) as Map<String, dynamic>;
    final universal = (root['universal'] as Map<String, dynamic>?) ?? const {};
    // Merged into every entry rather than repeated in each, so the standing
    // rabies line and the universal warning signs cannot go missing from an
    // entry by omission (breed-knowledge-base.md editorial rule 3).
    final universalSafety = _strings(universal['safetyNotes']);
    final universalWarnings = _strings(universal['warningSigns']);
    final universalSources = _sources(universal['sources']);

    final entries = <String, BreedKnowledge>{};
    final breeds = (root['breeds'] as Map<String, dynamic>?) ?? const {};
    for (final entry in breeds.entries) {
      final data = entry.value as Map<String, dynamic>;
      entries[entry.key] = BreedKnowledge(
        label: entry.key,
        name: (data['name'] as String?) ?? breedDisplayName(entry.key),
        aliases: _strings(data['aliases']),
        summary: (data['summary'] as String?) ?? '',
        traits: {
          for (final t in ((data['traits'] as Map<String, dynamic>?) ?? const {})
              .entries)
            _humanizeTraitKey(t.key): '${t.value}',
        },
        approach: _strings(data['approach']),
        avoid: _strings(data['avoid']),
        // Universal first: the signals that mean "stop" are the same whatever
        // the dog is, and a breed can only add to them.
        warningSigns: [...universalWarnings, ..._strings(data['warningSigns'])],
        safetyNotes: [...universalSafety, ..._strings(data['safetyNotes'])],
        indiaContext: (data['indiaContext'] as String?) ?? '',
        funFacts: _strings(data['funFacts']),
        sources: [..._sources(data['sources']), ...universalSources],
      );
    }
    return BreedKnowledgeBase(
      entries,
      (root['version'] as String?) ?? 'unknown',
    );
  }

  static List<String> _strings(Object? raw) => [
        if (raw is List)
          for (final item in raw)
            if (item is String) item,
      ];

  static List<BreedSource> _sources(Object? raw) => [
        if (raw is List)
          for (final item in raw)
            if (item is Map &&
                item['title'] is String &&
                item['url'] is String)
              BreedSource(
                title: item['title'] as String,
                url: item['url'] as String,
              ),
      ];

  /// `heatTolerance` → `Heat tolerance`. Keeps the JSON keys camelCase like
  /// every other schema in the project while the UI reads like English.
  static String _humanizeTraitKey(String key) {
    final spaced = key.replaceAllMapped(
      RegExp(r'(?<=[a-z])(?=[A-Z])'),
      (_) => ' ',
    );
    return '${spaced[0].toUpperCase()}${spaced.substring(1).toLowerCase()}';
  }
}

/// Loads and caches the knowledge base. `keepAlive`: the content is static for
/// the life of the process, so parsing it once and holding it is the whole
/// caching story (F012-T4).
final breedKnowledgeProvider = FutureProvider<BreedKnowledgeBase>((ref) async {
  final source = await rootBundle.loadString('assets/breeds/breed_knowledge.json');
  return BreedKnowledgeBase.parse(source);
});
