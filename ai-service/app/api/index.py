"""``/v1/dogs/{dogId}/photos/{photoId}/index`` — registration-path indexing.

POST embeds a photo the app already uploaded and recorded, writing the
service-owned fields and adding the vector to the live index. DELETE removes the
vector when a registrant deletes a photo. Both are auth-required and idempotent
(docs/02-architecture/api-spec.md#post-v1dogsdogidphotosphotoidindex).

In the F-007 shell the embed/index work is stubbed behind ``STUB_PIPELINE``, but
the Storage path is validated for real — a valid token does not make a request
honest (docs/02-architecture/security.md#the-trust-boundary).
"""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, Request

from app.api.models import IndexRemovedResponse, IndexRequest, IndexResponse
from app.auth import RequireUid
from app.config import Settings, get_settings
from app.errors import WarmingUp
from app.firebase.admin import validate_storage_path
from app.pipeline.stub import index_stub

router = APIRouter(tags=["index"])

_INDEX_PATH = "/dogs/{dog_id}/photos/{photo_id}/index"


@router.post(_INDEX_PATH, response_model=IndexResponse)
def index_photo(
    request: Request,
    uid: RequireUid,
    dog_id: str,
    photo_id: str,
    body: IndexRequest,
    settings: Annotated[Settings, Depends(get_settings)],
) -> IndexResponse:
    """Embed one registration photo and add its vector to the index."""
    validate_storage_path(dog_id, body.storage_path)

    if not settings.stub_pipeline:
        raise WarmingUp("Indexing pipeline is not available yet.")

    result = index_stub(settings)
    request.state.log_extra = {
        "stage": "index",
        "dogId": dog_id,
        "photoId": photo_id,
        "breedWritten": result.breed_written,
    }
    return result


@router.delete(_INDEX_PATH, response_model=IndexRemovedResponse)
def remove_photo_index(
    request: Request,
    uid: RequireUid,
    dog_id: str,
    photo_id: str,
) -> IndexRemovedResponse:
    """Remove a photo's vector from the live index (missing vectors → 200)."""
    request.state.log_extra = {"stage": "index-remove", "dogId": dog_id, "photoId": photo_id}
    return IndexRemovedResponse(removed=True)
