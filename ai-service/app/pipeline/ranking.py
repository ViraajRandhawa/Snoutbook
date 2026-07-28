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

from dataclasses import dataclass, field
from statistics import median

from app.api.schemas import Candidate, Match
from app.config import Settings
from app.pipeline.geo import distance_km
from app.search.index import Neighbor


@dataclass(frozen=True)
class BreedGuess:
    label: str
    confidence: float


@dataclass
class DogMeta:
    """Stored per-dog signals used for soft re-ranking (all optional)."""

    breed_top: list[BreedGuess] = field(default_factory=list)
    geohash: str | None = None


def breed_agreement(scan: list[BreedGuess], stored: list[BreedGuess]) -> float:
    """Confidence-weighted overlap of two top-3 breed lists, in [0,1].

    0 when either side is absent (docs/03-ai/confidence-and-matching.md). Uses
    ``min`` of the two confidences per shared label so agreement never exceeds
    either side's certainty; clamped to [0,1].
    """
    if not scan or not stored:
        return 0.0
    stored_conf = {g.label: g.confidence for g in stored}
    total = sum(min(g.confidence, stored_conf[g.label]) for g in scan if g.label in stored_conf)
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
    )


def aggregate(
    neighbors: list[Neighbor],
    settings: Settings,
    *,
    scan_breed: list[BreedGuess] | None = None,
    scan_geohash: str | None = None,
    dog_meta: dict[str, DogMeta] | None = None,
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
    """
    scan_breed = scan_breed or []
    dog_meta = dog_meta or {}
    # dogId -> (ordering score, reported raw cosine of that same photo)
    best: dict[str, tuple[float, float]] = {}
    for neighbor in neighbors:
        meta = dog_meta.get(neighbor.dog_id, DogMeta())
        adjusted = _adjusted(neighbor, settings, scan_breed, scan_geohash, meta)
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
    return Match(band=band_for(candidates, settings), candidates=candidates[:3])
