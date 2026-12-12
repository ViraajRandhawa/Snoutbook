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
    # Who found the dog (ADR-0025): "client" when the phone's box was accepted,
    # "server" when the service's detector ran. Additive; old clients ignore it.
    source: str | None = None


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


class BreedResponse(BaseModel):
    """200 body of POST /v1/breed — the registration-time breed estimate.

    Separate from ``AnalyzeResponse`` because the question is different: this
    asks "what kind of dog is this?" about a dog that does not exist yet, so
    there is no identity to search for and nothing to persist. ``photosUsed`` /
    ``photosRejected`` are the honesty channel — an estimate from one usable
    photo out of four is a weaker thing than one from four, and the app says so.
    """

    model_config = _CAMEL

    breed: Breed | None = None
    photos_used: int = Field(alias="photosUsed")
    photos_rejected: int = Field(alias="photosRejected")
    pipeline_version: str = Field(alias="pipelineVersion")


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
    # How much the scan's breed top-3 and the dog's agree (ADR-0036): sum of
    # min(p_scan, p_dog) over shared labels, 0..1. Omitted when either side has
    # no breed or is Indie/mixed. >= breed_gate_max_overlap reads "same breed".
    breed_agreement: float | None = Field(default=None, alias="breedAgreement")


class AreaScore(BaseModel):
    """One active dog of the scan's area (ADR-0038), shown or not. ``score`` is
    its best raw cosine, with no show floor and no breed gate; absent when the dog
    has no photo in search. Says nothing about where the dog is."""

    model_config = _CAMEL

    dog_id: str = Field(alias="dogId")
    score: float | None = None
    breed_agreement: float | None = Field(default=None, alias="breedAgreement")


class TopGuess(BaseModel):
    """The service's own guess for a pick (ADR-0038): the first candidate, else
    the best-scored dog of the area, however low."""

    model_config = _CAMEL

    dog_id: str = Field(alias="dogId")
    score: float


class Match(BaseModel):
    """Match block: the service-owned band and <=3 best-first candidates."""

    model_config = _CAMEL

    band: str  # high | mid | low — the service owns this (ADR-0010)
    candidates: list[Candidate] = Field(default_factory=list)
    # Only for a scan sent with ``pick=1`` (ADR-0038). areaScores is absent when
    # the scan carried no usable geohash and [] when nobody lives around; it is
    # sorted by dogId, so its order says nothing. areaTruncated is true or absent.
    area_scores: list[AreaScore] | None = Field(default=None, alias="areaScores")
    area_truncated: bool | None = Field(default=None, alias="areaTruncated")
    top: TopGuess | None = None


class MeetSlip(BaseModel):
    """What a meet earned: the slip the app shows under the result (ADR-0031)."""

    model_config = _CAMEL

    dog_id: str = Field(alias="dogId")
    points: int
    first: bool


class Confirmation(BaseModel):
    """What the app needs to file a confirmation for this scan (ADR-0036)."""

    model_config = _CAMEL

    scan_id: str = Field(alias="scanId")
    # Base64 JPEG of the service's own crop, long side <= 512 px, <= 140 KB.
    # Stored by the app exactly as received: its hash is on the receipt.
    crop: str


class AnalyzeResponse(BaseModel):
    """200 body of POST /v1/analyze. ``breed`` is omitted on breed-stage failure
    (response_model_exclude_none on the route), never faking a guess."""

    model_config = _CAMEL

    detection: Detection
    breed: Breed | None = None
    # Absent only on a pick=2 scan (ADR-0044): no visual ranking, no breed.
    match: Match | None = None
    pipeline_version: str = Field(alias="pipelineVersion")
    # The embedding model behind every score above (pick=1 scans, ADR-0038).
    model_id: str | None = Field(default=None, alias="modelId")
    # Present only when this scan earned a meet on the pack board (ADR-0031).
    meet: MeetSlip | None = None
    # Present only when there is something to confirm (a candidate, or an area dog
    # or "none of these" on a pick=1 scan) and the scan's receipt was written
    # (ADR-0036, ADR-0038).
    confirmation: Confirmation | None = None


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


class DeleteDogResponse(BaseModel):
    """200 body of ``DELETE /v1/dogs/{dogId}`` (ADR-0030).

    ``heldForReview`` is true when an open report keeps some of the dog's
    documents for a moderator; the dog is hidden from everyone either way.
    """

    model_config = _CAMEL

    deleted: bool
    held_for_review: bool = Field(default=False, alias="heldForReview")


class MeetRequest(BaseModel):
    """POST /v1/meets body: "yes, that's them" on a "Could this be…?" result."""

    model_config = _CAMEL

    dog_id: str = Field(alias="dogId", min_length=1, max_length=128)
    # The scan this answers (Duet M12), from its ``confirmation.scanId``.
    # Optional: older builds send only the dog.
    scan_id: str | None = Field(default=None, alias="scanId", min_length=1, max_length=128)


class DogTally(BaseModel):
    """What a counted quiz pick did on the dog board (ADR-0044): how many other
    people picked this dog this week, and whether nobody else had."""

    model_config = _CAMEL

    week_pickers: int = Field(alias="weekPickers")
    first_this_week: bool = Field(alias="firstThisWeek")


class MeetResponse(BaseModel):
    """``meet`` is null when nothing was earned (not offered, expired, your own
    dog, or met before): one answer, so it says nothing about why. ``dog`` is null
    when the pick counted nothing on the dog board (the same reasons, or counted
    today already); only a pick=2 scan's pick counts there."""

    meet: MeetSlip | None
    dog: DogTally | None = None


class UndoRequest(BaseModel):
    """POST /v1/meets/undo body ("Not {name}?", round 8): the pick scan to take back."""

    model_config = _CAMEL

    scan_id: str = Field(alias="scanId", min_length=1, max_length=128)


class UndoResponse(BaseModel):
    """``undone`` is false when there was nothing the caller may take back (not
    their pick, more than ten minutes ago, reviewed already, or gone): one
    answer, so it says nothing about why. ``points`` is what the picker lost."""

    model_config = _CAMEL

    undone: bool
    dog_id: str | None = Field(default=None, alias="dogId")
    points: int = 0


class BoardMeRequest(BaseModel):
    """PUT /v1/board/me body. Ignored since ADR-0044 (names always show); an old
    build still sends ``showName``."""

    model_config = _CAMEL

    show_name: bool | None = Field(default=None, alias="showName")


class BoardMeResponse(BaseModel):
    model_config = _CAMEL

    show_name: bool = Field(alias="showName")


class AppleRevokeRequest(BaseModel):
    """POST /v1/account/apple-revoke body (H11): a fresh Sign in with Apple
    authorization code, got just before deleting the account."""

    model_config = _CAMEL

    authorization_code: str = Field(alias="authorizationCode", min_length=1, max_length=2048)


class AppleRevokeResponse(BaseModel):
    """``revoked`` false never blocks deletion; ``reason`` is for logs and support."""

    model_config = _CAMEL

    revoked: bool
    reason: str
