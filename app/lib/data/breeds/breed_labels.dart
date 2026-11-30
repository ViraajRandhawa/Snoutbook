/// The breed display-label vocabulary — the app's mirror of the AI service's
/// `LABEL_SPACE` (`ai-service/app/pipeline/breed_labels.py`).
///
/// Two rules make this file worth having rather than free text:
///
///  1. **A breed is a joinable id, not a sentence.** The label is what the
///     knowledge content is keyed on, and what a scan's soft re-rank compares
///     against ([ADR-0008]). Free text would break both silently — "Indie",
///     "indie dog" and "desi" would be three different breeds to the machine
///     and one to a person.
///  2. **No raw model label may reach a user** (F-009 AC5). Everything here is
///     a curated slug; the classifier's ImageNet synsets never leave the
///     service.
///
/// The list is deliberately coarse where honesty demands it: family buckets
/// (`hound`, `terrier`, `spitz`, …) exist because a street dog is far more
/// often "some kind of hound" than any particular one, and `indie` / `mixed`
/// are first-class rather than a leftover "other".
library;

/// Slug → the name a person reads. Order here is the order the picker shows,
/// and it is not alphabetical on purpose: the two labels that describe most of
/// the dogs this app is for come first ([Principle 4] — Indies are first-class).
const Map<String, String> kBreedDisplayNames = {
  'indie': 'Indie (Indian Pariah)',
  'mixed': 'Mixed / unsure',
  'labrador-retriever': 'Labrador Retriever',
  'golden-retriever': 'Golden Retriever',
  'retriever': 'Retriever (other)',
  'german-shepherd': 'German Shepherd',
  'pomeranian': 'Pomeranian / Indian Spitz',
  'spitz': 'Spitz',
  'siberian-husky': 'Siberian Husky',
  'rottweiler': 'Rottweiler',
  'doberman': 'Doberman',
  'boxer': 'Boxer',
  'great-dane': 'Great Dane',
  'saint-bernard': 'Saint Bernard',
  'mastiff': 'Mastiff',
  'guardian-dog': 'Guardian dog',
  'mountain-dog': 'Mountain dog',
  'dalmatian': 'Dalmatian',
  'beagle': 'Beagle',
  'basset-hound': 'Basset Hound',
  'afghan-hound': 'Afghan Hound',
  'rhodesian-ridgeback': 'Rhodesian Ridgeback',
  'sighthound': 'Sighthound',
  'hound': 'Hound',
  'pit-bull': 'Pit Bull type',
  'terrier': 'Terrier',
  'schnauzer': 'Schnauzer',
  'yorkshire-terrier': 'Yorkshire Terrier',
  'boston-terrier': 'Boston Terrier',
  'cocker-spaniel': 'Cocker Spaniel',
  'spaniel': 'Spaniel',
  'pointer-setter': 'Pointer / Setter',
  'collie': 'Collie',
  'sheepdog': 'Sheepdog',
  'corgi': 'Corgi',
  'poodle': 'Poodle',
  'pug': 'Pug',
  'shih-tzu': 'Shih Tzu',
  'pekingese': 'Pekingese',
  'maltese': 'Maltese',
  'papillon': 'Papillon',
  'chihuahua': 'Chihuahua',
  'french-bulldog': 'French Bulldog',
  'toy-companion': 'Small companion breed',
};

/// The fallback every unknown label resolves to — never an empty breed, never
/// a raw slug shown to a person (breed-knowledge-base.md § fallback rule).
const String kMixedBreedLabel = 'mixed';

/// True when [label] is one this build knows. A dog registered by a newer app
/// version, or by a future label-space revision, must not crash an older one.
bool isKnownBreedLabel(String? label) =>
    label != null && kBreedDisplayNames.containsKey(label);

/// A breed nobody has confirmed, in the estimate voice. "Mixed / unsure" is not
/// a breed a dog can look mostly like.
String breedGuessText(String? label) =>
    label == kMixedBreedLabel || !isKnownBreedLabel(label)
        ? 'Looks mixed, or hard to tell'
        : 'Looks mostly ${breedDisplayName(label)}';

/// The human-readable name for [label], falling back to the `mixed` entry.
String breedDisplayName(String? label) =>
    kBreedDisplayNames[label] ?? kBreedDisplayNames[kMixedBreedLabel]!;
