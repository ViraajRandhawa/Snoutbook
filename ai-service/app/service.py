"""Composition root — builds the pipeline the routers use.

Stub mode returns fakes with no model load (cheap enough for the app factory).
Real mode is the explicit startup path (called from the lifespan handler, never at
import time): load models, build the FAISS index, rebuild it from Firestore. The
rebuild duration is logged and watched — > 15 s is the ADR-0007 revisit trigger.
"""

from __future__ import annotations

import logging
from time import perf_counter

from app.admin.store import AdminStore
from app.config import Settings
from app.pipeline.base import Pipeline
from app.pipeline.registry import build_breed, build_detector, build_embedder
from app.pipeline.stub import StubPipeline

logger = logging.getLogger("pawid")

# ADR-0007: rebuild-on-boot is the recovery path; watch its duration.
_REBUILD_BUDGET_MS = 15_000


def build_pipeline(settings: Settings, store: AdminStore | None = None) -> Pipeline:
    """Return the configured pipeline. Pass ``store`` to inject persistence (the
    in-memory store for local/smoke runs); defaults to Firebase in real mode."""
    if settings.stub_pipeline:
        logger.info("pipeline ready (STUB mode — no models loaded)", extra={"mode": "stub"})
        return StubPipeline(settings)

    from app.pipeline.real import RealPipeline
    from app.search.index import VectorIndex

    load_start = perf_counter()
    detector = build_detector(settings.active_detector)
    embedder = build_embedder(settings.active_embedder)
    breed = build_breed(settings.active_breed)
    load_ms = int((perf_counter() - load_start) * 1000)

    if store is None and settings.backend == "supabase":
        from app.admin.supa.store import SupabaseAdminStore

        store = SupabaseAdminStore.from_settings(settings)
    if store is None:
        from app.admin.firebase import FirebaseAdminStore

        store = FirebaseAdminStore(settings)

    pipeline = RealPipeline(settings, detector, embedder, breed, VectorIndex(embedder.dim), store)

    rebuild_start = perf_counter()
    pipeline.rebuild_index()
    rebuild_ms = int((perf_counter() - rebuild_start) * 1000)

    logger.info(
        "pipeline ready (REAL mode)",
        extra={
            "mode": "real",
            "modelLoadMs": load_ms,
            "indexRebuildMs": rebuild_ms,
            "indexSize": pipeline.index_size,
            "detector": detector.model_id,
            "embedder": embedder.model_id,
            "breed": breed.model_id,
            "pipelineVersion": settings.pipeline_version,
        },
    )
    if rebuild_ms > _REBUILD_BUDGET_MS:
        logger.warning(
            "index rebuild exceeded the 15s budget — revisit ADR-0007 (GCS snapshot)",
            extra={"indexRebuildMs": rebuild_ms, "indexSize": pipeline.index_size},
        )
    return pipeline
