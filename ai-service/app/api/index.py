"""POST/DELETE /v1/dogs/{dogId}/photos/{photoId}/index — registration indexing.

Contract: docs/02-architecture/api-spec.md. POST indexes a body/face photo the app
already uploaded to Storage (fetch -> detect/crop/embed -> Firestore write ->
FAISS add, + first-photo breedEstimate). DELETE removes the vector. Both are
idempotent; a missing vector on DELETE still returns removed=true (the index
converges on rebuild, ADR-0007).

**Authorization lives here (BUG-009).** These two routes are the only place in
the system where a client can cause an Admin SDK write, and the Admin SDK
bypasses `firestore.rules` by design — so a missing check here is not one
endpoint being permissive, it is a hole *around* the whole rules layer. Both
routes therefore verify that the caller registered the dog before doing anything
at all, and the object path is derived from the URL rather than taken from the
request body.
"""

from __future__ import annotations

from fastapi import APIRouter, BackgroundTasks
from starlette.concurrency import run_in_threadpool

from app.api.meets import BoardDep, NotifierDep, add_after_index
from app.api.schemas import DeleteResponse, IndexRequest, IndexResponse
from app.deps import AuthedUid, GuardDep, PipelineDep
from app.errors import NotFound
from app.load_guard import INDEX_PER_UID_WAITING

router = APIRouter(tags=["index"])


def _authorize(pipeline: PipelineDep, dog_id: str, uid: str) -> None:
    """Require that ``uid`` registered ``dog_id``, or raise 404.

    404 rather than 403 on purpose: a 403 confirms the dog exists, which turns
    this endpoint into an id oracle. "No such dog" and "not your dog" are
    deliberately indistinguishable from outside.
    """
    if pipeline.dog_registrant(dog_id) != uid:
        raise NotFound("No such dog, or it isn't yours.")


@router.post("/dogs/{dog_id}/photos/{photo_id}/index", response_model=IndexResponse)
async def index_photo(
    dog_id: str,
    photo_id: str,
    body: IndexRequest,
    pipeline: PipelineDep,
    board: BoardDep,
    notifier: NotifierDep,
    background: BackgroundTasks,
    guard: GuardDep,
    uid: AuthedUid,
) -> IndexResponse:
    # Reads the dog's owner (a database call on Supabase): off the event loop (H17).
    await run_in_threadpool(_authorize, pipeline, dog_id, uid)
    # `body` is accepted and ignored: `storagePath` stays in the schema so
    # existing app builds keep working, but the pipeline derives the path from
    # the URL now (BUG-009 — see `canonical_storage_path`). Deleting the field
    # outright is an api-spec break for a client we can't upgrade atomically.
    del body

    def index() -> IndexResponse:
        result = pipeline.index_photo(dog_id, photo_id)
        # A dog counts as added once it has a checked photo in search (ADR-0031).
        # The first one is also "new dog nearby" for its pin's cell (ADR-0044).
        if result.indexed and add_after_index(board, uid, dog_id):
            background.add_task(notifier.dog_added, dog_id)
        return result

    # A new dog's photos arrive together: they queue behind each other (H7).
    return await guard.run(index, uid=uid, may_wait=INDEX_PER_UID_WAITING)


@router.delete("/dogs/{dog_id}/photos/{photo_id}/index", response_model=DeleteResponse)
def delete_photo_index(
    dog_id: str,
    photo_id: str,
    pipeline: PipelineDep,
    uid: AuthedUid,
) -> DeleteResponse:
    _authorize(pipeline, dog_id, uid)
    return pipeline.delete_photo(dog_id, photo_id)


@router.delete("/dogs/{dog_id}/index", response_model=DeleteResponse)
def delete_dog_index(
    dog_id: str,
    pipeline: PipelineDep,
    uid: AuthedUid,
) -> DeleteResponse:
    """Take a whole dog out of search now (ADR-0029). The app calls it when the
    owner archives or deletes the dog, *before* a delete removes the document
    (the ownership check reads it). Best effort: the next index rebuild, at most
    ``INDEX_TTL_SECONDS`` later, drops archived and deleted dogs on its own."""
    _authorize(pipeline, dog_id, uid)
    return pipeline.remove_dog(dog_id)
