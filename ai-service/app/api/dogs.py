"""DELETE /v1/dogs/{dogId} — "Delete for good" (ADR-0030).

Contract: docs/02-architecture/api-spec.md. The owner confirms in the app by
typing the dog's name; this route then, in this order:

1. checks the caller registered the dog (404 otherwise, as on the index
   routes: "no such dog" and "not yours" look the same from outside). This
   must come first, while the dog document still names its registrant;
2. takes the dog out of the in-memory search index (``remove_dog``, ADR-0029),
   so it can never be a scan match again, not even until the next rebuild;
3. erases it in Firestore: every document under ``dogs/{dogId}``, its map pin,
   then the dog itself (``app/admin/dog_purge.py``, shared with the daily
   Modal job that finishes deletes an open report held back).

Clients cannot hard-delete a dog under ``firestore.rules``, so this is the only
way a dog is deleted. A second call after success is a 404, which the app reads
as "already gone".
"""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, Request

from app.admin.dog_eraser import DogEraser
from app.api.index import _authorize
from app.api.schemas import DeleteDogResponse
from app.deps import AuthedUid, PipelineDep

router = APIRouter(tags=["dogs"])


def get_dog_eraser(request: Request) -> DogEraser:
    """The process-wide eraser set up next to the pipeline (main.py)."""
    return request.app.state.dog_eraser


EraserDep = Annotated[DogEraser, Depends(get_dog_eraser)]


@router.delete("/dogs/{dog_id}", response_model=DeleteDogResponse)
async def delete_dog(
    dog_id: str,
    pipeline: PipelineDep,
    eraser: EraserDep,
    uid: AuthedUid,
) -> DeleteDogResponse:
    _authorize(pipeline, dog_id, uid)
    pipeline.remove_dog(dog_id)
    outcome = eraser.erase(dog_id)
    return DeleteDogResponse(deleted=True, heldForReview=not outcome.finished)
