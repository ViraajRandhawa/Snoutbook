"""Spec-shaped stub responses, served while the real models are unbuilt.

Every value here is deterministic and obviously synthetic. The stub's job is
only to answer the exact api-spec schema so the app's ``ai_client`` and the
service's routes can be wired and tested before F-008/9/10 replace it with
inference. In particular the scan stub returns ``band: low`` with no
candidates — the honest empty-index verdict (docs/03-ai/identification-
pipeline.md#failure--edge-behavior-normative), not a fabricated match.
"""

from __future__ import annotations

from app.api.models import (
    AnalyzeResponse,
    Breed,
    BreedLabel,
    Candidate,
    Detection,
    IndexResponse,
    Match,
    Quality,
)
from app.config import Settings

# A fixed, plainly-synthetic quality record reused by both stub paths.
_STUB_QUALITY = Quality(dog_confidence=0.90, bbox_area=0.30, sharpness=0.70)
_STUB_BBOX = [0.25, 0.20, 0.50, 0.60]


def _stub_breed(model_id: str) -> Breed:
    return Breed(
        top=[
            BreedLabel(label="indie", confidence=0.72),
            BreedLabel(label="labrador-retriever", confidence=0.11),
            BreedLabel(label="german-shepherd", confidence=0.05),
        ],
        indie_or_mix=True,
        model_id=model_id,
    )


def analyze_stub(settings: Settings) -> AnalyzeResponse:
    """A schema-complete scan result: dog found, ``low`` band, no candidates."""
    return AnalyzeResponse(
        detection=Detection(found=True, bbox=list(_STUB_BBOX), quality=_STUB_QUALITY),
        breed=_stub_breed(settings.active_breed),
        match=Match(band="low", candidates=[]),
        pipeline_version=settings.pipeline_version,
    )


def index_stub(settings: Settings) -> IndexResponse:
    """A schema-complete index result: photo accepted, breed written."""
    return IndexResponse(indexed=True, quality=_STUB_QUALITY, breed_written=True)


# Exposed for tests that want to assert the app renders a candidate list; the
# live low-band stub never emits these, but the shape must round-trip.
def sample_candidates() -> list[Candidate]:
    return [Candidate(dog_id="stub-dog-1", score=0.87), Candidate(dog_id="stub-dog-2", score=0.61)]
