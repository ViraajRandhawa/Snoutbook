"""POST/DELETE /v1/dogs/{dogId}/photos/{photoId}/index — registration indexing.

Contract: docs/02-architecture/api-spec.md. POST indexes a body/face photo the app
already uploaded to Storage (fetch -> detect/crop/embed -> Firestore write ->
FAISS add, + first-photo breedEstimate). DELETE removes the vector. Both are
idempotent; a missing vector on DELETE still returns removed=true (the index
converges on rebuild, ADR-0007).
"""

from __future__ import annotations

from fastapi import APIRouter

from app.api.schemas import DeleteResponse, IndexRequest, IndexResponse
from app.deps import AuthedUid, PipelineDep

router = APIRouter(tags=["index"])


@router.post("/dogs/{dog_id}/photos/{photo_id}/index", response_model=IndexResponse)
async def index_photo(
    dog_id: str,
    photo_id: str,
    body: IndexRequest,
    pipeline: PipelineDep,
    _uid: AuthedUid,
) -> IndexResponse:
    return pipeline.index_photo(dog_id, photo_id, body.storage_path)


@router.delete("/dogs/{dog_id}/photos/{photo_id}/index", response_model=DeleteResponse)
async def delete_photo_index(
    dog_id: str,
    photo_id: str,
    pipeline: PipelineDep,
    _uid: AuthedUid,
) -> DeleteResponse:
    return pipeline.delete_photo(dog_id, photo_id)
