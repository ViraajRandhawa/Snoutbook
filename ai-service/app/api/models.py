"""Wire models for the pipeline endpoints — the api-spec made executable.

These mirror docs/02-architecture/api-spec.md field-for-field; the contract and
these classes move together. JSON is camelCase (a shared base applies a
snake_case → camelCase alias generator), scores/confidences are floats in
``[0, 1]``, and ids are Firestore document ids.
"""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, ConfigDict
from pydantic.alias_generators import to_camel

Band = Literal["high", "mid", "low"]


class CamelModel(BaseModel):
    """Base: snake_case fields in Python, camelCase on the wire."""

    model_config = ConfigDict(
        alias_generator=to_camel,
        populate_by_name=True,
        protected_namespaces=(),
    )


class Quality(CamelModel):
    """The quality-gate record for a crop (api-spec ``detection.quality``)."""

    dog_confidence: float
    bbox_area: float
    sharpness: float


class Detection(CamelModel):
    """Stage-1 detection result. In a 200 a dog was found (no-dog is a 422)."""

    found: bool
    bbox: list[float]
    quality: Quality


class BreedLabel(CamelModel):
    """One ``(label, confidence)`` entry of the breed top-list."""

    label: str
    confidence: float


class Breed(CamelModel):
    """Stage-2b breed estimate — display plus soft signal, never load-bearing."""

    top: list[BreedLabel]
    indie_or_mix: bool
    model_id: str


class Candidate(CamelModel):
    """A matched dog and its aggregated score (best-first, already re-ranked)."""

    dog_id: str
    score: float


class Match(CamelModel):
    """Stage-5 verdict. The service owns band policy; ``low`` ⇒ no candidates."""

    band: Band
    candidates: list[Candidate] = []


class AnalyzeResponse(CamelModel):
    """``POST /v1/analyze`` 200 body.

    ``breed`` is optional: the degradation ladder omits it on breed-model
    failure and identity continues (docs/03-ai/identification-pipeline.md).
    """

    detection: Detection
    breed: Breed | None = None
    match: Match
    pipeline_version: str


class IndexRequest(CamelModel):
    """``POST …/index`` body — a Storage path the app already uploaded."""

    storage_path: str


class IndexResponse(CamelModel):
    """``POST …/index`` 200 body."""

    indexed: bool
    quality: Quality
    breed_written: bool


class IndexRemovedResponse(CamelModel):
    """``DELETE …/index`` 200 body."""

    removed: bool
