/// A small client-side check for slurs and obvious abuse in comments (F-016).
///
/// This is a speed bump, not moderation. It stops the most obvious words
/// before they are posted; reports, blocks and the maintainer's review do the
/// real work. Someone determined to get around it will. What it must not do is
/// stop ordinary comments, so it matches whole words, not substrings, except
/// for a short list of strings that are never part of an innocent word.
///
/// Words that also mean something ordinary in a dog app are left out on
/// purpose: "kutta"/"kutti" (dog), "dick" (a name), "bc" (because),
/// "chink" ("a chink in the armour").
///
/// Covers English and common Hindi/Hinglish, in Latin and Devanagari script.
library;

/// Shown when a comment is blocked. Plain, and does not repeat the word.
const kFilteredCommentMessage =
    'Your comment has words we don’t allow. Please change them and try again.';

/// Whole words. A comment is blocked if any word in it is one of these.
const _words = <String>[
  // English
  'cunt', 'cunts', 'bitch', 'bitches', 'whore', 'whores', 'slut', 'sluts',
  'fag', 'fags', 'faggot', 'faggots', 'retard', 'retards', 'retarded',
  'kike', 'kikes', 'spic', 'spics', 'tranny', 'trannies',
  'paki', 'pakis', 'asshole', 'assholes', 'bastard', 'bastards', 'dickhead',
  'twat', 'twats', 'wanker', 'wankers', 'kys', 'fuk', 'fuking', 'fck',
  'fcking', 'fking',
  // Hinglish
  'gandu', 'gaandu', 'randi', 'randwa', 'lund', 'lauda', 'lavda', 'loda',
  'lodu', 'harami', 'haramzada', 'haramzade', 'haramkhor', 'chamar',
  // Not "katwa": a town in West Bengal (L13). "randi" stays: here the slur
  // is far the commoner reading than the name.
  'bhangi', 'katua', 'chinki', 'bsdk',
  // Devanagari
  'गांडू', 'गान्डू', 'रंडी', 'लंड', 'लौड़ा', 'लोडू', 'हरामी', 'हरामज़ादा',
  'हरामखोर', 'चमार', 'भंगी', 'कटुआ',
];

/// Strings blocked anywhere inside a word. Only ones that never occur inside
/// an innocent word belong here.
const _fragments = <String>[
  'fuck', 'nigger', 'nigga', 'motherfuck',
  'madarchod', 'maderchod', 'behenchod', 'bhenchod', 'benchod',
  'bhosdi', 'bhosad', 'chutiya', 'chutiye', 'chutia',
  'मादरचोद', 'बहनचोद', 'भेनचोद', 'भोसड़', 'भोसडी', 'चूतिया', 'चुतिया',
];

/// Phrases, matched on whole words.
const _phrases = <String>[
  'kill yourself', 'kill urself', 'hope you die',
];

/// Leetspeak and symbol stand-ins for letters.
const _leet = <String, String>{
  '0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't',
  '@': 'a', r'$': 's', '!': 'i', '*': 'u',
};

final _wordSet = {for (final w in _words) ..._forms(w)};
// Fragments are not collapsed: "nigger" would become "niger", inside
// "Nigeria".
final _fragmentList = [for (final f in _fragments) _normalise(f)];
final _phraseList = [for (final p in _phrases) ' ${_normalise(p)} '];

/// True when [text] contains a blocked word, fragment or phrase.
bool commentIsBlocked(String text) {
  // Read twice: once with symbols as letters ("b1tch"), once with symbols as
  // spaces ("bitch!"), because either reading alone misses the other case.
  for (final words in [
    _tokenise(text, leet: true),
    _tokenise(text, leet: false),
  ]) {
    final joined = ' ${words.join(' ')} ';
    if (_phraseList.any(joined.contains)) return true;
    for (final w in words) {
      final squeezed = _squeeze(w);
      if (_wordSet.contains(w) || _wordSet.contains(squeezed)) return true;
      if (_fragmentList.any((f) => w.contains(f) || squeezed.contains(f))) {
        return true;
      }
    }
  }
  return false;
}

/// A list entry as written and with every doubled letter collapsed, so a
/// typed word with stretched letters ("faggggot" → "fagot") still matches.
Iterable<String> _forms(String s) {
  final n = _normalise(s);
  return {n, _collapse(n)};
}

String _normalise(String s) => _tokenise(s, leet: false).join(' ');

/// Splits [text] into lower-case words of letters (Latin or Devanagari).
/// Runs of single letters are joined, so "f u c k" and "f.u.c.k" are read as
/// one word.
List<String> _tokenise(String text, {required bool leet}) {
  // Zero-width joiners shape Devanagari but would split a word in two.
  var s = text.toLowerCase().replaceAll(RegExp('[\u200C\u200D]'), '');
  if (leet) {
    s = s.split('').map((c) => _leet[c] ?? c).join();
  }
  // Devanagari nukta: one letter can be typed precomposed or as letter +
  // nukta. Fold both to the letter without it.
  s = s
      .replaceAll('ड़', 'ड') // ड़ → ड
      .replaceAll('ढ़', 'ढ') // ढ़ → ढ
      .replaceAll('ज़', 'ज') // ज़ → ज
      .replaceAll('़', '');
  final raw = s
      .split(RegExp(r'[^a-zऀ-ॿ]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final out = <String>[];
  final run = StringBuffer();
  for (final w in raw) {
    if (w.length == 1) {
      run.write(w);
      continue;
    }
    if (run.isNotEmpty) {
      out.add(run.toString());
      run.clear();
    }
    out.add(w);
  }
  if (run.isNotEmpty) out.add(run.toString());
  return out;
}

/// Collapses runs of three or more of the same letter ("fuuuck" → "fuck",
/// "bitchhh" → "bitch"). Runs of two are kept: plenty of ordinary words have
/// them ("pakki" is not "paki").
String _squeeze(String w) => w.replaceAllMapped(
      RegExp(r'(.)\1{2,}'),
      (m) => m.group(1)!,
    );

/// Collapses every run of the same letter to one.
String _collapse(String w) {
  final b = StringBuffer();
  String? prev;
  for (final c in w.split('')) {
    if (c != prev) b.write(c);
    prev = c;
  }
  return b.toString();
}
