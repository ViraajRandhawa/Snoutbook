"""Breed label mapping table (F-009) — the ONLY place raw model labels exist.

Everything downstream (API, Firestore, app) speaks curated ``breedId``s. This maps
the 121 ImageNet dog synsets (indices 151-268, 273-275) to a ~30-slug display space
plus ``indie`` / ``mixed`` (docs/03-ai/breed-classification.md#v1-approach).

Versioned as part of ``pipelineVersion``: any change to these tables changes the
breed output and MUST bump ``MAPPING_VERSION`` and the registry row.

The Indie problem: no classifier has an Indian Pariah class, so a real Indie
collapses onto its nearest primitive/pariah-alike neighbours. ``INDIE_TRIGGER_INDICES``
are exactly those classes — the mass on them is the heuristic's strongest signal.
"""

from __future__ import annotations

MAPPING_VERSION = "breedmap-2026-07-a"

# ImageNet-1k indices that are dogs — the softmax is restricted to these so
# non-dog classes can never leak a breed guess.
DOG_CLASS_INDICES: tuple[int, ...] = (*range(151, 269), 273, 274, 275)

# Raw ImageNet index -> curated display breedId. Rare/near-duplicate breeds
# collapse to a family slug; breeds common in India stay specific.
RAW_TO_DISPLAY: dict[int, str] = {
    # Toy / companion
    151: "chihuahua",
    152: "toy-companion",
    153: "maltese",
    154: "pekingese",
    155: "shih-tzu",
    156: "toy-companion",
    157: "papillon",
    158: "toy-companion",
    252: "toy-companion",
    254: "pug",
    259: "pomeranian",
    262: "toy-companion",
    265: "poodle",
    266: "poodle",
    267: "poodle",
    223: "toy-companion",
    237: "toy-companion",
    # Hounds
    159: "rhodesian-ridgeback",
    160: "afghan-hound",
    161: "basset-hound",
    162: "beagle",
    163: "hound",
    164: "hound",
    165: "hound",
    166: "hound",
    167: "hound",
    168: "hound",
    174: "hound",
    175: "hound",
    169: "sighthound",
    170: "sighthound",
    171: "sighthound",
    172: "sighthound",
    176: "sighthound",
    177: "sighthound",
    # Terriers
    179: "pit-bull",
    180: "pit-bull",
    181: "terrier",
    182: "terrier",
    183: "terrier",
    184: "terrier",
    185: "terrier",
    186: "terrier",
    187: "yorkshire-terrier",
    188: "terrier",
    189: "terrier",
    190: "terrier",
    191: "terrier",
    192: "terrier",
    193: "terrier",
    194: "terrier",
    195: "boston-terrier",
    196: "schnauzer",
    197: "schnauzer",
    198: "schnauzer",
    199: "terrier",
    200: "terrier",
    201: "terrier",
    202: "terrier",
    203: "terrier",
    # Sporting: retrievers / pointers / setters / spaniels
    205: "retriever",
    206: "retriever",
    207: "golden-retriever",
    208: "labrador-retriever",
    209: "retriever",
    178: "pointer-setter",
    210: "pointer-setter",
    211: "pointer-setter",
    212: "pointer-setter",
    213: "pointer-setter",
    214: "pointer-setter",
    215: "spaniel",
    216: "spaniel",
    217: "spaniel",
    218: "spaniel",
    219: "cocker-spaniel",
    220: "spaniel",
    221: "spaniel",
    # Herding
    224: "sheepdog",
    225: "sheepdog",
    226: "sheepdog",
    229: "sheepdog",
    230: "sheepdog",
    233: "sheepdog",
    231: "collie",
    232: "collie",
    235: "german-shepherd",
    263: "corgi",
    264: "corgi",
    # Working / guardian / mountain
    234: "rottweiler",
    236: "doberman",
    242: "boxer",
    243: "mastiff",
    244: "mastiff",
    245: "french-bulldog",
    246: "great-dane",
    247: "saint-bernard",
    251: "dalmatian",
    222: "guardian-dog",
    228: "guardian-dog",
    255: "guardian-dog",
    257: "guardian-dog",
    238: "mountain-dog",
    239: "mountain-dog",
    240: "mountain-dog",
    241: "mountain-dog",
    256: "mountain-dog",
    # Spitz / northern
    248: "spitz",
    249: "spitz",
    250: "siberian-husky",
    258: "spitz",
    260: "spitz",
    261: "spitz",
    # Primitive / pariah-alikes -> indie; unclassifiable -> mixed
    173: "indie",
    227: "indie",
    253: "indie",
    273: "indie",
    274: "indie",
    275: "indie",
    268: "mixed",
    204: "mixed",
}

# Classes a real Indian Pariah/community dog most often collapses onto — dingo,
# basenji, dhole, African hunting dog, Ibizan Podenco, kelpie. High mass here is
# the primary indie signal (docs/03-ai/breed-classification.md#the-indie-problem).
INDIE_TRIGGER_INDICES: frozenset[int] = frozenset({173, 227, 253, 273, 274, 275})

# Special display ids the heuristic can promote (never raw model classes).
INDIE_LABEL = "indie"
MIXED_LABEL = "mixed"

# breedId -> coarse breed group, for the "top-3 spans >= 3 groups" spread rule.
DISPLAY_GROUP: dict[str, str] = {
    "chihuahua": "toy",
    "maltese": "toy",
    "pekingese": "toy",
    "shih-tzu": "toy",
    "papillon": "toy",
    "pug": "toy",
    "pomeranian": "toy",
    "poodle": "toy",
    "toy-companion": "toy",
    "french-bulldog": "toy",
    "boston-terrier": "toy",
    "yorkshire-terrier": "toy",
    "rhodesian-ridgeback": "hound",
    "afghan-hound": "hound",
    "basset-hound": "hound",
    "beagle": "hound",
    "hound": "hound",
    "sighthound": "hound",
    "pointer-setter": "sporting",
    "retriever": "sporting",
    "golden-retriever": "sporting",
    "labrador-retriever": "sporting",
    "spaniel": "sporting",
    "cocker-spaniel": "sporting",
    "terrier": "terrier",
    "schnauzer": "terrier",
    "pit-bull": "terrier",
    "sheepdog": "herding",
    "collie": "herding",
    "corgi": "herding",
    "german-shepherd": "herding",
    "rottweiler": "working",
    "doberman": "working",
    "boxer": "working",
    "mastiff": "working",
    "great-dane": "working",
    "saint-bernard": "working",
    "guardian-dog": "working",
    "mountain-dog": "working",
    "dalmatian": "working",
    "spitz": "spitz",
    "siberian-husky": "spitz",
    "indie": "primitive",
    "mixed": "primitive",
}

# Every label a client can ever see (AC5: no raw model label may leak).
LABEL_SPACE: frozenset[str] = frozenset(RAW_TO_DISPLAY.values()) | {INDIE_LABEL, MIXED_LABEL}
