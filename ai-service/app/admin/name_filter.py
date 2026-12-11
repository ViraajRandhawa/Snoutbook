"""The app's comment word filter (app/lib/features/comments/application/
comment_filter.dart), for text the service itself sends to people: a dog's name
in a push notification.

The app checks comments before posting, but a dog's name reaches strangers'
lock screens through "New dog nearby" with no check at all, and anything that
signs in can write a dog document straight through the Firestore API. So the
service checks the name it is about to send. The word lists are the Dart file's
own; ``tests/test_name_filter.py`` fails when the two drift apart.

Standalone (no ``app`` imports), like ``push.py``, so the tests in
``deploy/modal`` can load it from this folder.
"""

from __future__ import annotations

import re

# fmt: off
_WORDS = (
    "cunt", "cunts", "bitch", "bitches", "whore", "whores", "slut", "sluts",
    "fag", "fags", "faggot", "faggots", "retard", "retards", "retarded",
    "kike", "kikes", "spic", "spics", "tranny", "trannies",
    "paki", "pakis", "asshole", "assholes", "bastard", "bastards", "dickhead",
    "twat", "twats", "wanker", "wankers", "kys", "fuk", "fuking", "fck",
    "fcking", "fking",
    "gandu", "gaandu", "randi", "randwa", "lund", "lauda", "lavda", "loda",
    "lodu", "harami", "haramzada", "haramzade", "haramkhor", "chamar",
    "bhangi", "katua", "katwa", "chinki", "bsdk",
    "गांडू", "गान्डू", "रंडी", "लंड", "लौड़ा", "लोडू", "हरामी", "हरामज़ादा",
    "हरामखोर", "चमार", "भंगी", "कटुआ",
)

_FRAGMENTS = (
    "fuck", "nigger", "nigga", "motherfuck",
    "madarchod", "maderchod", "behenchod", "bhenchod", "benchod",
    "bhosdi", "bhosad", "chutiya", "chutiye", "chutia",
    "मादरचोद", "बहनचोद", "भेनचोद", "भोसड़", "भोसडी", "चूतिया", "चुतिया",
)
# fmt: on

_PHRASES = ("kill yourself", "kill urself", "hope you die")

_LEET = {
    "0": "o",
    "1": "i",
    "3": "e",
    "4": "a",
    "5": "s",
    "7": "t",
    "@": "a",
    "$": "s",
    "!": "i",
    "*": "u",
}

_JOINERS = re.compile("[‌‍]")
_SPLIT = re.compile("[^a-zऀ-ॿ]+")
_RUN = re.compile(r"(.)\1{2,}")
# Devanagari letters with a nukta, precomposed and decomposed, read as the bare letter.
_NUKTA = (("ड़", "ड"), ("ढ़", "ढ"), ("ज़", "ज"), ("़", ""))


def _tokenise(text: str, *, leet: bool) -> list[str]:
    s = _JOINERS.sub("", text.lower())
    if leet:
        s = "".join(_LEET.get(c, c) for c in s)
    for a, b in _NUKTA:
        s = s.replace(a, b)
    out: list[str] = []
    run = ""
    for w in (w for w in _SPLIT.split(s) if w):
        # "f u c k": single letters in a row join into one word.
        if len(w) == 1:
            run += w
            continue
        if run:
            out.append(run)
            run = ""
        out.append(w)
    if run:
        out.append(run)
    return out


def _normalise(s: str) -> str:
    return " ".join(_tokenise(s, leet=False))


def _collapse(w: str) -> str:
    return re.sub(r"(.)\1+", r"\1", w)


def _squeeze(w: str) -> str:
    return _RUN.sub(r"\1", w)


_WORD_SET = frozenset(f for w in _WORDS for f in (_normalise(w), _collapse(_normalise(w))))
_FRAGMENT_LIST = tuple(_normalise(f) for f in _FRAGMENTS)
_PHRASE_LIST = tuple(f" {_normalise(p)} " for p in _PHRASES)


def is_blocked(text: str) -> bool:
    """True when [text] holds a word the app would refuse in a comment."""
    for words in (_tokenise(text, leet=True), _tokenise(text, leet=False)):
        joined = f" {' '.join(words)} "
        if any(p in joined for p in _PHRASE_LIST):
            return True
        for w in words:
            squeezed = _squeeze(w)
            if w in _WORD_SET or squeezed in _WORD_SET:
                return True
            if any(f in w or f in squeezed for f in _FRAGMENT_LIST):
                return True
    return False
