"""Stage 4-5 — soft re-rank, per-dog aggregation, confidence band (F-010 + policy).

Implements docs/03-ai/confidence-and-matching.md. The policy lives in the service
(ADR-0010: the app renders bands, never derives them). The margin rule is the
anti-twin clause: two near-identical Indies both scoring high must produce a
question, not an assertion.

Banding has two routes to a verdict (ADR-0019): the original absolute-threshold
one, and a **background-normalized** one that reads the top score against the
scores the same scan produced for every other dog. The absolute route alone made
the whole policy a hostage to one embedder's cosine scale — a number nobody can
know before field data exists, and one that changes meaning entirely on a model
swap. The normalized route asks the scale-free question instead: does this dog
stand out from the crowd this photo was compared against?
"""

from __future__ import annotations

import hashlib
from dataclasses import dataclass, field
from statistics import median

import numpy as np

from app.api.schemas import Candidate, Match
from app.config import Settings
from app.pipeline.breed_labels import INDIE_LABEL, LABEL_SPACE, MIXED_LABEL
from app.pipeline.geo import decode_center, distance_km
from app.search.index import Neighbor


@dataclass(frozen=True)
class BreedGuess:
    label: str
    confidence: float


@dataclass
class DogMeta:
    """Stored per-dog signals used for soft re-ranking (all optional).

    ``active`` is false for an archived dog (``status != "active"``): such a dog
    is never a scan match (round 3, Vortex: "never a scan match ... for anyone").
    A dog with no ``status`` field at all predates the field and counts as active.
    """

    breed_top: list[BreedGuess] = field(default_factory=list)
    geohash: str | None = None
    active: bool = True
    indie_or_mix: bool = False
    # ``street`` | ``pet`` | None, and who registered it (ADR-0038): a pet whose
    # pin is off is offered by place to its own registrant only.
    kind: str | None = None
    registrant: str | None = None


def area_dogs(
    dog_meta: dict[str, DogMeta],
    cells: list[str],
    *,
    uid: str | None,
    pinned_pets: set[str] | None,
    cap: int,
    salt: str,
) -> tuple[list[str], bool]:
    """The active dogs a scan in ``cells`` may offer (ADR-0038), and whether
    ``cap`` cut any.

    A dog whose kind isn't ``street`` counts only with its pin on, or for the
    person who registered it. ``pinned_pets`` None means the pins aren't known
    right now: everyone else's pets are left out (fail closed).

    The service can't tell who is nearest, so the cut is the scan's own cell
    first, then an order unrelated to the visual score (a hash of this scan's
    ``salt`` and the dog): cutting by score would bias the picks it collects.
    """
    nearby = set(cells)
    own = cells[0]
    found: list[tuple[bool, bytes, str]] = []
    for dog_id, meta in dog_meta.items():
        # No registrant (they deleted their account): the rules take no pick of it.
        if not meta.active or not meta.geohash or not meta.registrant:
            continue
        cell = meta.geohash[: len(own)].lower()
        if cell not in nearby:
            continue
        mine = uid is not None and meta.registrant == uid
        shown = meta.kind == "street" or (pinned_pets is not None and dog_id in pinned_pets)
        if not (mine or shown):
            continue
        order = hashlib.sha256(f"{salt}:{dog_id}".encode()).digest()
        found.append((cell != own, order, dog_id))
    found.sort()
    return [dog_id for _far, _order, dog_id in found[:cap]], len(found) > cap


# Labels that say "no single breed": a dog carrying one is compatible with any
# scan, and a scan carrying one is compatible with any dog (the Indie problem,
# docs/03-ai/breed-classification.md). Breed may narrow, never wrongly exclude.
_OPEN_LABELS = frozenset({INDIE_LABEL, MIXED_LABEL})


def breed_compatible(scan: list[BreedGuess], scan_indie_or_mix: bool, meta: DogMeta) -> bool:
    """Whether a dog could be the breed this scan estimated (ADR-0029).

    True unless both sides name pure breeds and their top-3 lists share none.
    Unknown on either side, or Indie/mixed on either side, is compatible: an
    Indie that the classifier calls a "basenji" must still be found.
    """
    if not scan or not meta.breed_top:
        return True
    if scan_indie_or_mix or meta.indie_or_mix:
        return True
    scan_labels = {g.label for g in scan}
    stored = {g.label for g in meta.breed_top}
    if scan_labels & _OPEN_LABELS or stored & _OPEN_LABELS:
        return True
    return bool(scan_labels & stored)


def in_area(scan_geohash: str | None, meta: DogMeta, settings: Settings) -> bool:
    """The dog's coarse home cell is within ``geo_near_km`` of the scan's."""
    return geo_proximity(scan_geohash, meta.geohash, settings) > 0.0


def prior_dogs(
    dog_meta: dict[str, DogMeta],
    settings: Settings,
    *,
    scan_breed: list[BreedGuess],
    scan_indie_or_mix: bool,
    scan_geohash: str | None,
) -> frozenset[str] | None:
    """The dogs a scan checks first: in the scan's area **and** of a compatible
    breed (ADR-0029). None when the scan carries neither signal.

    Each signal narrows only when the scan has it: no location → breed alone,
    no breed → area alone. A dog with no stored location can't be *in* the area,
    so with a scan location it is left to the whole-index fallback.
    """
    has_geo = scan_geohash is not None and decode_center(scan_geohash) is not None
    if not has_geo and not scan_breed:
        return None
    return frozenset(
        dog_id
        for dog_id, meta in dog_meta.items()
        if meta.active
        and (not has_geo or in_area(scan_geohash, meta, settings))
        and breed_compatible(scan_breed, scan_indie_or_mix, meta)
    )


def breed_agreement(scan: list[BreedGuess], stored: list[BreedGuess]) -> float:
    """Confidence-weighted overlap of two top-3 breed lists, in [0,1].

    0 when either side is absent (docs/03-ai/confidence-and-matching.md). Uses
    ``min`` of the two confidences per shared label so agreement never exceeds
    either side's certainty; clamped to [0,1].
    """
    if not scan or not stored:
        return 0.0

    def merged(guesses: list[BreedGuess]) -> dict[str, float]:
        # "indie" and "mixed" both say "no single breed". A dog stored as Indie
        # before "mixed" could be promoted must still agree with a scan of it.
        out: dict[str, float] = {}
        for g in guesses:
            key = INDIE_LABEL if g.label in _OPEN_LABELS else g.label
            out[key] = max(out.get(key, 0.0), g.confidence)
        return out

    stored_conf = merged(stored)
    total = sum(min(c, stored_conf[k]) for k, c in merged(scan).items() if k in stored_conf)
    return max(0.0, min(1.0, total))


def geo_proximity(scan_geohash: str | None, dog_geohash: str | None, settings: Settings) -> float:
    """1.0 same geohash-5 cell, 0.5 within ``geo_near_km``, 0 otherwise/absent.

    Absent location on either side is 0 — *no signal*, never a penalty: the
    overwhelming majority of dogs registered before location capture existed have
    no geohash at all, and they must not be pushed down the ranking for it. The
    weights are one-sided bonuses for exactly this reason.
    """
    distance = distance_km(scan_geohash, dog_geohash)
    if distance is None:
        return 0.0
    if distance <= 0.0:
        return 1.0
    return 0.5 if distance <= settings.geo_near_km else 0.0


def _adjusted(
    neighbor: Neighbor,
    settings: Settings,
    scan_breed: list[BreedGuess],
    scan_geohash: str | None,
    meta: DogMeta,
    in_prior: bool = False,
) -> float:
    """Cosine plus the bounded soft bonuses, clamped back into [0, 1].

    The clamp is the api-spec's 0..1 contract made true (BUG-012). Adding a
    bonus to an already-normalized cosine can exceed 1.0 — at the current
    weights, up to 1.10 — which the app would render as "110% match" and which
    makes ``separation()``'s headroom term go negative.

    This value **orders** candidates. It is never reported and never banded —
    see ``aggregate``.
    """
    return (
        neighbor.score
        + settings.w_breed * breed_agreement(scan_breed, meta.breed_top)
        + settings.w_geo * geo_proximity(scan_geohash, meta.geohash, settings)
        + (settings.w_prior if in_prior and neighbor.score >= settings.prior_floor else 0.0)
    )


def aggregate(
    neighbors: list[Neighbor],
    settings: Settings,
    *,
    scan_breed: list[BreedGuess] | None = None,
    scan_geohash: str | None = None,
    dog_meta: dict[str, DogMeta] | None = None,
    prior: frozenset[str] | None = None,
) -> list[Candidate]:
    """Per-dog aggregation: **order** by the adjusted score, **report** the raw cosine.

    Max (not mean) so a dog's best photo represents it — mean would punish dogs
    for having varied photos. Returns dogs ranked best-first (all of them; band
    logic decides how many surface).

    The split between the ordering value and the reported one is the fix for
    BUG-012 and BUG-013, which were one bug wearing two symptoms. Soft signals
    used to be *added into* the reported score, which meant:

    * a same-cell geo bonus pushed a cosine of 1.0 to 1.06, so the app rendered
      a literal **"100% match"** — produced by *location*, not by looking at the
      dog — and ``separation()``'s ``1 - baseline`` headroom went negative,
      silently switching off the entire ADR-0019 safety route; and
    * that same 0.06 carried an **unregistered** Labrador from 0.5541 to 0.6141,
      across ``band_mid``, so the app said "Possible match — this might be
      someone we know" about a stranger.

    Both disappear once the two roles are separated. The invariant now holds by
    construction rather than by choosing small weights: **no soft signal can
    move a candidate across a band boundary**, because the band never sees them.
    What the weights still do — and all they were ever justified in doing under
    [ADR-0008] — is decide which of two similar dogs is shown first.

    ``prior`` (ADR-0029) is the set of dogs in the scan's area and of a
    compatible breed. One of them that already looks like the photo (raw cosine
    at least ``prior_floor``) is shown before dogs from elsewhere, unless an
    outsider leads it by more than ``w_prior``; below the floor nothing is
    preferred and the whole index decides, so a dog seen far from home is still
    found. Like the soft weights, it only orders: bands read the raw cosine.
    Dogs whose meta says they are archived never appear at all.
    """
    scan_breed = scan_breed or []
    dog_meta = dog_meta or {}
    # dogId -> (ordering score, reported raw cosine of that same photo)
    best: dict[str, tuple[float, float]] = {}
    for neighbor in neighbors:
        meta = dog_meta.get(neighbor.dog_id, DogMeta())
        if not meta.active:
            continue
        in_prior = prior is not None and neighbor.dog_id in prior
        adjusted = _adjusted(neighbor, settings, scan_breed, scan_geohash, meta, in_prior)
        current = best.get(neighbor.dog_id)
        if current is None or adjusted > current[0]:
            best[neighbor.dog_id] = (adjusted, neighbor.score)
    ranked = sorted(best.items(), key=lambda kv: kv[1][0], reverse=True)
    return [
        Candidate(
            dogId=dog_id,
            score=round(raw, 4),
            nearby=_is_nearby(scan_geohash, dog_meta.get(dog_id), settings),
        )
        for dog_id, (_ordering, raw) in ranked
    ]


def _is_nearby(scan_geohash: str | None, meta: DogMeta | None, settings: Settings) -> bool | None:
    """Whether this dog's coarse home area is near the scanner — None when either
    side has no location, so the app can tell "not nearby" from "unknown"."""
    if scan_geohash is None or meta is None or meta.geohash is None:
        return None
    return geo_proximity(scan_geohash, meta.geohash, settings) > 0.0


def impostor_baseline(candidates: list[Candidate], settings: Settings) -> float | None:
    """The score this scan gave a *typical wrong* dog — the median of everyone
    below the top candidate — or None when too few competitors exist to estimate it.

    This is the reference the normalized band reads against. The median (not the
    mean) so one near-twin sitting just under the top dog can't drag the baseline
    up and mask the very ambiguity the margin rule exists to catch.
    """
    others = [c.score for c in candidates[1:]]
    if len(others) < settings.band_min_impostors:
        return None
    return median(others)


def separation(candidates: list[Candidate], settings: Settings) -> float | None:
    """How far the top dog stands above the crowd, as a fraction of the headroom
    left above that crowd. None when there is no crowd to measure against.

    ``(s1 - baseline) / (1 - baseline)``: 1.0 means a perfect score against a
    typical-looking field, 0.0 means the best dog looks exactly as much like this
    photo as the wrong dogs do. Being a ratio of two cosines from the same scan,
    it is unchanged by whatever absolute scale the active embedder happens to
    produce — which is what makes it survive a model swap that absolute thresholds
    would not.
    """
    baseline = impostor_baseline(candidates, settings)
    if baseline is None:
        return None
    headroom = 1.0 - baseline
    if headroom <= 1e-6:
        return None
    return (candidates[0].score - baseline) / headroom


def band_for(candidates: list[Candidate], settings: Settings) -> str:
    """high | mid | low from the best two scores, the margin rule, and separation.

    Which evidence is available depends on how big the gallery is, and the policy
    says so out loud rather than pretending one rule fits both regimes:

    * **Too few competitors to characterise** (a young gallery — today's reality):
      the absolute similarity is all there is, so it decides alone. This is safe
      precisely *because* the gallery is small — with one registered dog there is
      only one dog the service can possibly be wrong about, and the measured odds
      of a stranger clearing ``band_high`` against any one dog are well under the
      2% false-high goal (docs/03-ai/model-registry.md).
    * **A real field to compare against:** absolute similarity alone stops being
      evidence, because with enough dogs on file *somebody* always looks similar.
      ``high`` then additionally requires the top dog to stand out from the field.
      The bar therefore tightens on its own as the gallery grows, which is the
      behaviour a fixed number could never have.
    """
    if not candidates:
        return "low"

    s1 = candidates[0].score
    s2 = candidates[1].score if len(candidates) > 1 else 0.0
    margin = s1 - s2
    sep = separation(candidates, settings)

    if sep is None:
        if s1 >= settings.band_high and margin >= settings.margin_min:
            return "high"
        return "mid" if s1 >= settings.band_mid else "low"

    if s1 >= settings.band_high and sep >= settings.band_high_sep and margin >= settings.margin_min:
        return "high"
    # Falling through with a high score but no margin is the anti-twin case: two
    # near-identical dogs must produce a question, not a coin-flip assertion.
    # The floor is the interlock on the normalized route — separation is a ratio,
    # and a ratio is happy to crown the best of a uniformly terrible field.
    if s1 >= settings.band_mid or (sep >= settings.band_mid_sep and s1 >= settings.band_floor):
        return "mid"
    return "low"


def build_match(candidates: list[Candidate], settings: Settings) -> Match:
    """Assemble the match block: band + best-first candidates (<=3), on every band.

    ADR-0020: `low` no longer hides its candidates. The band still decides how the app
    *speaks* — assert (high), ask (mid), hedge (low) — but a dead-end "no match found"
    throws away information the service already computed and ends the scan on nothing.
    Surfacing the closest dog with its real score lets the app say "closest we know,
    and probably not them" instead. The anti-false-`high` property is untouched: this
    changes the payload of `low`, never the thresholds that let a match claim `high`.

    Candidates come back empty only when there genuinely are none (empty index / no
    neighbors) — the one case where there is no dog to show.
    """
    shown = [c for c in candidates[:3] if c.score >= settings.show_floor]
    return Match(band=band_for(candidates, settings), candidates=shown)


@dataclass(frozen=True)
class GateRemoval:
    """One candidate the breed gate took out, with what it was decided on (logged)."""

    dog_id: str
    scan_breed: str
    scan_confidence: float
    dog_breed: str
    dog_confidence: float
    overlap: float
    score: float


def _by_label(guesses: list[BreedGuess]) -> dict[str, float]:
    out: dict[str, float] = {}
    for g in guesses:
        out[g.label] = max(out.get(g.label, 0.0), g.confidence)
    return out


def breed_overlap(scan: list[BreedGuess], stored: list[BreedGuess]) -> float:
    """How much of the two breed lists agrees: sum of min(p_scan, p_dog) over
    the labels they share. 0 when nothing is shared, at most 1."""
    a, b = _by_label(scan), _by_label(stored)
    return min(1.0, sum(min(p, b[label]) for label, p in a.items() if label in b))


def _confident_pure_top(guesses: list[BreedGuess], settings: Settings) -> BreedGuess | None:
    """The top guess when the list names one known pure breed confidently, else
    None. Any open label (indie, mixed) or an unknown slug means no gate."""
    if not guesses or any(g.label in _OPEN_LABELS for g in guesses):
        return None
    top = max(guesses, key=lambda g: g.confidence)
    if top.label not in LABEL_SPACE or top.confidence < settings.breed_gate_min_confidence:
        return None
    return top


def breed_gate(
    candidates: list[Candidate],
    settings: Settings,
    *,
    scan_breed: list[BreedGuess],
    scan_indie_or_mix: bool,
    dog_meta: dict[str, DogMeta],
) -> tuple[list[Candidate], list[GateRemoval]]:
    """Take out the dogs that are plainly another breed (ADR-0035).

    The dog side is the dog's own breed (the registrant's ``breedLabel``, else
    the estimate averaged over its registration photos), never the one photo
    that matched, so one odd photo cannot exclude a dog. Indie, mixed or
    unknown on either side keeps the dog, so community dogs stay findable, and
    a cosine of at least ``breed_gate_cosine_override`` keeps it whatever the
    breeds say. Removed dogs are gone from the band too: a beagle is no twin
    of a Labrador, so it must not cost the Labrador its margin.
    """
    if not settings.breed_gate or scan_indie_or_mix:
        return candidates, []
    scan_top = _confident_pure_top(scan_breed, settings)
    if scan_top is None:
        return candidates, []
    kept: list[Candidate] = []
    removed: list[GateRemoval] = []
    for candidate in candidates:
        meta = dog_meta.get(candidate.dog_id)
        dog_top = None
        if meta is not None and not meta.indie_or_mix:
            dog_top = _confident_pure_top(meta.breed_top, settings)
        if (
            meta is None
            or dog_top is None
            or candidate.score >= settings.breed_gate_cosine_override
        ):
            kept.append(candidate)
            continue
        overlap = breed_overlap(scan_breed, meta.breed_top)
        if overlap >= settings.breed_gate_max_overlap:
            kept.append(candidate)
            continue
        removed.append(
            GateRemoval(
                dog_id=candidate.dog_id,
                scan_breed=scan_top.label,
                scan_confidence=round(scan_top.confidence, 3),
                dog_breed=dog_top.label,
                dog_confidence=round(dog_top.confidence, 3),
                overlap=round(overlap, 3),
                score=candidate.score,
            )
        )
    return kept, removed


def collapse_duplicates(
    candidates: list[Candidate],
    dog_photos: dict[str, list[list[float]]],
    settings: Settings,
) -> tuple[list[Candidate], list[tuple[str, str]]]:
    """One row per dog, even when the dog was registered twice (ADR-0035).

    A candidate with a photo at least ``duplicate_photo_cosine`` from a photo of
    a better-ranked candidate is the same dog again: it is dropped, and the band
    is read without it, so a dog's own duplicate can't eat its margin. Returns
    the kept candidates and (dropped, kept-as) pairs.
    """
    kept: list[Candidate] = []
    kept_vecs: list[np.ndarray | None] = []
    merged: list[tuple[str, str]] = []
    for candidate in candidates:
        raw = dog_photos.get(candidate.dog_id)
        vecs = None
        if raw:
            vecs = np.asarray(raw, dtype="float32")
            vecs /= np.maximum(np.linalg.norm(vecs, axis=1, keepdims=True), 1e-12)
        twin = None
        if vecs is not None:
            for other, other_vecs in zip(kept, kept_vecs, strict=True):
                if other_vecs is None:
                    continue
                if float((vecs @ other_vecs.T).max()) >= settings.duplicate_photo_cosine:
                    twin = other.dog_id
                    break
        if twin is not None:
            merged.append((candidate.dog_id, twin))
            continue
        kept.append(candidate)
        kept_vecs.append(vecs)
    return kept, merged
