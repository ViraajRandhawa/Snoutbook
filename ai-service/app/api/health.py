"""``GET /v1/healthz`` — unauthenticated liveness/readiness probe.

Contract: docs/02-architecture/api-spec.md#get-v1healthz. The response model is
that contract made executable — keep the two in lockstep. Camel-case JSON keys
are produced from snake_case fields via aliases.
"""

from typing import Annotated

from fastapi import APIRouter, Depends
from pydantic import BaseModel, ConfigDict, Field

from app.config import Settings, get_settings

router = APIRouter(tags=["health"])


class ModelIds(BaseModel):
    """Active model ids reported to clients and health checks."""

    detector: str
    embedder: str
    breed: str


class HealthResponse(BaseModel):
    """Shape of the ``/v1/healthz`` payload."""

    # Allow the ``model_ids`` field name (the ``model_`` prefix is otherwise
    # reserved by pydantic) and construction by field name as well as alias.
    model_config = ConfigDict(populate_by_name=True, protected_namespaces=())

    status: str
    index_size: int = Field(alias="indexSize")
    pipeline_version: str = Field(alias="pipelineVersion")
    model_ids: ModelIds = Field(alias="modelIds")


@router.get("/healthz", response_model=HealthResponse)
def healthz(settings: Annotated[Settings, Depends(get_settings)]) -> HealthResponse:
    """Report service health and identity.

    ``indexSize`` is 0 in the walking skeleton — the FAISS index is built at M2
    (docs/02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md).
    """
    return HealthResponse(
        status="ok",
        index_size=0,
        pipeline_version=settings.pipeline_version,
        model_ids=ModelIds(
            detector=settings.active_detector,
            embedder=settings.active_embedder,
            breed=settings.active_breed,
        ),
    )
