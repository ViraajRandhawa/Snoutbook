"""Pydantic request/response models — the API Spec made executable.

These models ARE docs/02-architecture/api-spec.md: a mismatch between the two is
a bug in whichever changed without the other (Coding Standards § Python types).
JSON is camelCase (aliases); construction by field name is allowed so pipeline
code builds them with snake_case.
"""

from pydantic import BaseModel, ConfigDict, Field

_CAMEL = ConfigDict(populate_by_name=True)


class Quality(BaseModel):
    """The quality gate's record — written to the photo doc and echoed in scans."""

    model_config = _CAMEL

    dog_confidence: float = Field(alias="dogConfidence")
    bbox_area: float = Field(alias="bboxArea")
    sharpness: float


class Detection(BaseModel):
    """Stage-1 detection block. ``bbox`` is [x, y, w, h] in pixels of the input."""

    model_config = _CAMEL

    found: bool
    bbox: list[float] | None = None
    quality: Quality | None = None


class BreedLabel(BaseModel):
    """One ranked breed guess in the display label space."""

    label: str
    confidence: float


class Breed(BaseModel):
    """Breed estimate block — display fact + soft signal (never identity)."""

    model_config = _CAMEL

    top: list[BreedLabel]
    indie_or_mix: bool = Field(alias="indieOrMix")
    model_id: str = Field(alias="modelId")


class Candidate(BaseModel):
    """A ranked dog candidate: which dog, and its aggregated match score.

    ``nearby`` is tri-state on purpose: true/false when both the scanner and the
    dog have a coarse location to compare, **null** when either doesn't — so the
    app can say "seen around here" without ever implying "not from around here"
    about a dog that simply has no location on file.
    """

    model_config = _CAMEL

    dog_id: str = Field(alias="dogId")
    score: float
    nearby: bool | None = None


class Match(BaseModel):
    """Match block: the service-owned band and <=3 best-first candidates."""

    band: str  # high | mid | low — the service owns this (ADR-0010)
    candidates: list[Candidate] = Field(default_factory=list)


class AnalyzeResponse(BaseModel):
    """200 body of POST /v1/analyze. ``breed`` is omitted on breed-stage failure
    (response_model_exclude_none on the route), never faking a guess."""

    model_config = _CAMEL

    detection: Detection
    breed: Breed | None = None
    match: Match
    pipeline_version: str = Field(alias="pipelineVersion")


class IndexRequest(BaseModel):
    """POST /v1/dogs/{dogId}/photos/{photoId}/index body."""

    model_config = _CAMEL

    storage_path: str = Field(alias="storagePath")


class IndexResponse(BaseModel):
    """200 body of the index POST."""

    model_config = _CAMEL

    indexed: bool
    quality: Quality
    breed_written: bool = Field(alias="breedWritten")


class DeleteResponse(BaseModel):
    """200 body of the index DELETE."""

    removed: bool
