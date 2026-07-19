"""Stage 4-5 — soft re-rank, per-dog aggregation, confidence band (F-010 + policy).

Implements docs/03-ai/confidence-and-matching.md. The policy lives in the service
(ADR-0010: the app renders bands, never derives them). Soft-signal weights start at
0 — the honest pure-embedding baseline — but the mechanism ships now; M3 calibration
turns weights on only if they earn their keep. The margin rule is the anti-twin
clause: two near-identical Indies both scoring high must produce a question, not an
assertion.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from app.api.schemas import Candidate, Match
from app.config import Settings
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


def geo_proximity(scan_geohash: str | None, dog_geohash: str | None) -> float:
    """1.0 same geohash-5 cell, 0.5 adjacent, 0 otherwise/absent.

    Adjacency here is a shared-4-char-prefix proxy; true geohash neighbor
    computation is deferred to M3 (when w_geo is calibrated from 0 — F011 / the
    calibration procedure). Inert while w_geo == 0.
    """
    if not scan_geohash or not dog_geohash:
        return 0.0
    if scan_geohash == dog_geohash:
        return 1.0
    if scan_geohash[:4] == dog_geohash[:4]:
        return 0.5
    return 0.0


def _adjusted(
    neighbor: Neighbor,
    settings: Settings,
    scan_breed: list[BreedGuess],
    scan_geohash: str | None,
    meta: DogMeta,
) -> float:
    return (
        neighbor.score
        + settings.w_breed * breed_agreement(scan_breed, meta.breed_top)
        + settings.w_geo * geo_proximity(scan_geohash, meta.geohash)
    )


def aggregate(
    neighbors: list[Neighbor],
    settings: Settings,
    *,
    scan_breed: list[BreedGuess] | None = None,
    scan_geohash: str | None = None,
    dog_meta: dict[str, DogMeta] | None = None,
) -> list[Candidate]:
    """Per-dog aggregation: score(dog) = max adjusted score over its photos.

    Max (not mean) so a dog's best photo represents it — mean would punish dogs
    for having varied photos. Returns dogs ranked best-first (all of them; band
    logic decides how many surface).
    """
    scan_breed = scan_breed or []
    dog_meta = dog_meta or {}
    best: dict[str, float] = {}
    for neighbor in neighbors:
        meta = dog_meta.get(neighbor.dog_id, DogMeta())
        adjusted = _adjusted(neighbor, settings, scan_breed, scan_geohash, meta)
        if adjusted > best.get(neighbor.dog_id, float("-inf")):
            best[neighbor.dog_id] = adjusted
    ranked = sorted(best.items(), key=lambda kv: kv[1], reverse=True)
    return [Candidate(dogId=dog_id, score=round(score, 4)) for dog_id, score in ranked]


def band_for(candidates: list[Candidate], settings: Settings) -> str:
    """high | mid | low from the best two scores + the margin rule."""
    s1 = candidates[0].score if candidates else 0.0
    s2 = candidates[1].score if len(candidates) > 1 else 0.0
    margin = s1 - s2
    if s1 >= settings.band_high and margin >= settings.margin_min:
        return "high"
    if s1 >= settings.band_mid:
        # Includes the high-score-without-margin case (anti-twin): a question, not
        # an assertion.
        return "mid"
    return "low"


def build_match(candidates: list[Candidate], settings: Settings) -> Match:
    """Assemble the match block: band + best-first candidates (<=3; empty on low)."""
    band = band_for(candidates, settings)
    surfaced = [] if band == "low" else candidates[:3]
    return Match(band=band, candidates=surfaced)
