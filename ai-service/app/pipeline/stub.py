"""StubPipeline — shaped fakes behind STUB_PIPELINE (F007-T2).

Lets the contract, auth, and error architecture be exercised (and the repo's fast
test gate run) with zero heavy dependencies. It still validates the upload via
``decode_image`` so INVALID_IMAGE behaves identically to real mode (F007-AC4).
Returns an honest ``low`` band (empty index) — a stub must not fake a match.
"""

from __future__ import annotations

from app.api.schemas import (
    AnalyzeResponse,
    Breed,
    BreedLabel,
    BreedResponse,
    DeleteResponse,
    Detection,
    IndexResponse,
    Match,
    Quality,
)
from app.config import Settings
from app.pipeline.base import ModelIds, decode_image
from app.pipeline.client_detection import ClientDetection

_STUB_QUALITY = Quality(dogConfidence=0.95, bboxArea=0.42, sharpness=0.81)


class StubPipeline:
    """Contract-complete fakes; no torch, no faiss, no Firebase."""

    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    @property
    def index_size(self) -> int:
        return 0

    @property
    def model_ids(self) -> ModelIds:
        return ModelIds(
            self._settings.active_detector,
            self._settings.active_embedder,
            self._settings.active_breed,
        )

    def analyze(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
        pick: bool = False,
    ) -> AnalyzeResponse:
        decode_image(image_bytes)  # validate the upload exactly as real mode does
        return AnalyzeResponse(
            detection=Detection(found=True, bbox=[64.0, 48.0, 320.0, 300.0], quality=_STUB_QUALITY),
            breed=Breed(
                top=[
                    BreedLabel(label="indie", confidence=0.62),
                    BreedLabel(label="labrador-retriever", confidence=0.11),
                ],
                indieOrMix=True,
                modelId="stub-breed",
            ),
            match=Match(band="low", candidates=[]),
            pipelineVersion=self._settings.pipeline_version,
        )

    def analyze_area(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
    ) -> AnalyzeResponse:
        decode_image(image_bytes)
        return AnalyzeResponse(
            detection=Detection(found=True, bbox=[64.0, 48.0, 320.0, 300.0], quality=_STUB_QUALITY),
            pipelineVersion=self._settings.pipeline_version,
        )

    def breed_from_photos(self, images: list[bytes]) -> BreedResponse:
        for data in images:
            decode_image(data)  # validate every upload exactly as real mode does
        return BreedResponse(
            breed=Breed(
                top=[
                    BreedLabel(label="indie", confidence=0.58),
                    BreedLabel(label="hound", confidence=0.14),
                ],
                indieOrMix=True,
                modelId="stub-breed",
            ),
            photosUsed=len(images),
            photosRejected=0,
            pipelineVersion=self._settings.pipeline_version,
        )

    def dog_registrant(self, dog_id: str) -> str | None:
        # Stub mode has no Firestore, so every dog "belongs to" the dev uid that
        # `authorized_uid` hands out when AUTH_ENABLED is false. That keeps the
        # contract tests exercising the happy path; the *real* authorization
        # behaviour (BUG-009) is tested against RealPipeline + InMemoryAdminStore,
        # where ownership is actually modelled.
        return self._settings.dev_uid

    def index_photo(self, dog_id: str, photo_id: str) -> IndexResponse:
        return IndexResponse(indexed=True, quality=_STUB_QUALITY, breedWritten=True)

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse:
        return DeleteResponse(removed=True)

    def remove_dog(self, dog_id: str) -> DeleteResponse:
        return DeleteResponse(removed=True)
