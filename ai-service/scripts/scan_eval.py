"""Scan eval for ADR-0029: area + breed first, archived dogs out.

Runs on Modal (``modal run deploy/modal/scan_eval.py``) because it needs the
models and the dev Firestore credentials; see that file for the guard rails.

Read-only by construction: Firestore is streamed once into memory (one pass
over ``dogs``, one over the ``photos`` collection group), every Firestore write
method is patched to raise, and everything after the load runs on the copy.
The only other reads are the timed per-candidate ``get()`` calls that reproduce
the old scan path's cost, on a small sample.

Queries are real registered photos (re-scans): each photo with inline bytes goes
through detect -> gate -> embed -> breed once, then every ranking variant runs
on that vector.

* **Re-scan (leave one photo out):** the query photo is removed from the index;
  the dog's other photos stay. Only dogs with 2+ indexed photos count. Measures
  top-1 / top-3, how often 'high' is right, and how often it is wrong.
* **Stranger (leave one dog out):** every photo of the query's dog is removed, so
  any 'high' is a false match. This is the twin/look-alike guard: preferring
  local dogs must not raise it.
* Each runs with the scan at the dog's own cell, with no location (a gallery
  photo without GPS), and at a far cell (a dog seen far from home).

"before" is the code as deployed (global top-20, archived dogs searchable,
dog meta read per scan). "after" is ADR-0029 over a grid of w_prior x prior_floor.
"""

from __future__ import annotations

import base64
import statistics
import time
from dataclasses import dataclass, replace
from typing import Any

from app.config import Settings
from app.pipeline.base import decode_image
from app.pipeline.breed_labels import INDIE_LABEL, MIXED_LABEL
from app.pipeline.gate import gate
from app.pipeline.geo import distance_km
from app.pipeline.ranking import BreedGuess, DogMeta, aggregate, band_for, prior_dogs
from app.pipeline.real import _scan_breed
from app.search.index import VectorIndex

FAR_CELLS = ("tdr1y", "ttnfv", "te7ud")  # Bengaluru, Delhi, Mumbai
GRID_W = (0.04, 0.06, 0.08, 0.10, 0.12)
GRID_FLOOR = (0.40, 0.50, 0.60)
MAX_QUERIES_PER_DOG = 3
MAX_QUERIES = 400
QUERY_BUDGET_S = 11 * 60  # stop embedding queries in time to rank and report
TIMED_LIVE_READS = 25
_OPEN = {INDIE_LABEL, MIXED_LABEL}


@dataclass
class Query:
    photo_id: str
    dog_id: str
    vector: list[float]
    breed: list[BreedGuess]
    indie: bool


def deny_firestore_writes() -> None:
    """Make every Firestore write path raise for the rest of the process."""
    from google.cloud.firestore_v1 import batch, bulk_writer, document, transaction

    def _deny(*_a: object, **_k: object) -> None:
        raise RuntimeError("scan_eval is read-only: a Firestore write was attempted")

    for cls, names in (
        (document.DocumentReference, ("set", "update", "delete", "create")),
        (batch.WriteBatch, ("commit", "set", "update", "delete", "create")),
        (transaction.Transaction, ("commit", "set", "update", "delete", "create")),
        (bulk_writer.BulkWriter, ("set", "update", "delete", "create")),
    ):
        for name in names:
            if hasattr(cls, name):
                setattr(cls, name, _deny)


def load(db: Any, embed_model_id: str) -> dict[str, Any]:  # noqa: ANN401
    """One stream of dogs, one of photos. Returns the in-memory gallery."""
    from app.admin.firebase import _META_FIELDS, dog_meta_from_doc

    t0 = time.perf_counter()
    meta = {
        snap.id: dog_meta_from_doc(snap.to_dict() or {})
        for snap in db.collection("dogs").select(list(_META_FIELDS)).stream()
    }
    meta_s = time.perf_counter() - t0

    embeddings: list[tuple[str, str, list[float]]] = []
    images: dict[str, tuple[str, bytes]] = {}
    photo_docs = 0
    no_bytes = 0
    for doc in (
        db.collection_group("photos")
        .select(["embedding", "embeddingModelId", "inlineData", "type"])
        .stream()
    ):
        photo_docs += 1
        data = doc.to_dict() or {}
        dog_id = doc.reference.parent.parent.id
        if data.get("embeddingModelId") == embed_model_id and data.get("embedding"):
            embeddings.append((doc.id, dog_id, list(data["embedding"])))
        if data.get("type") in ("body", "face"):
            inline = data.get("inlineData")
            if isinstance(inline, str) and inline:
                try:
                    images[doc.id] = (dog_id, base64.b64decode(inline, validate=True))
                except (ValueError, TypeError):
                    no_bytes += 1
            else:
                no_bytes += 1
    return {
        "meta": meta,
        "embeddings": embeddings,
        "images": images,
        "counts": {
            "dogDocs": len(meta),
            "activeDogs": sum(1 for m in meta.values() if m.active),
            "archivedDogs": sum(1 for m in meta.values() if not m.active),
            "photoDocs": photo_docs,
            "indexedPhotos": len(embeddings),
            "orphanIndexedPhotos": sum(1 for _, d, _ in embeddings if d not in meta),
            "archivedIndexedPhotos": sum(
                1 for _, d, _ in embeddings if d in meta and not meta[d].active
            ),
            "photosWithoutBytes": no_bytes,
        },
        "metaStreamS": round(meta_s, 2),
    }


def build_queries(pipeline: Any, gallery: dict[str, Any], settings: Settings) -> dict[str, Any]:  # noqa: ANN401, E501
    indexed = {pid for pid, _, _ in gallery["embeddings"]}
    per_dog: dict[str, int] = {}
    queries: list[Query] = []
    skipped: dict[str, int] = {}
    t0 = time.perf_counter()
    per_query: list[float] = []
    for photo_id, (dog_id, payload) in sorted(gallery["images"].items()):
        if photo_id not in indexed or per_dog.get(dog_id, 0) >= MAX_QUERIES_PER_DOG:
            continue
        if len(queries) >= MAX_QUERIES or time.perf_counter() - t0 > QUERY_BUDGET_S:
            skipped["budget"] = skipped.get("budget", 0) + 1
            continue
        q0 = time.perf_counter()
        try:
            image = decode_image(payload)
            crop, _quality, _primary = gate(image, pipeline._detector.detect(image), settings)
            vector = pipeline._embedder.embed(crop)
            block = pipeline._safe_breed(crop, None)
        except Exception as exc:  # a registered photo the gate now refuses
            skipped[type(exc).__name__] = skipped.get(type(exc).__name__, 0) + 1
            continue
        per_query.append(time.perf_counter() - q0)
        per_dog[dog_id] = per_dog.get(dog_id, 0) + 1
        queries.append(
            Query(
                photo_id,
                dog_id,
                vector.tolist(),
                _scan_breed(block),
                bool(block is not None and block.indie_or_mix),
            )
        )
    return {
        "queries": queries,
        "skipped": skipped,
        "embedS": round(statistics.mean(per_query), 2) if per_query else None,
    }


def _far(home: str | None) -> str:
    for cell in FAR_CELLS:
        d = distance_km(home, cell) if home else None
        if d is None or d > 500:
            return cell
    return FAR_CELLS[0]


def _is_open(meta: DogMeta | None) -> bool:
    if meta is None:
        return False
    return meta.indie_or_mix or any(g.label in _OPEN for g in meta.breed_top)


class Variant:
    """One ranking configuration over its own index."""

    def __init__(
        self,
        name: str,
        settings: Settings,
        embeddings: list[tuple[str, str, list[float]]],
        meta: dict[str, DogMeta],
        *,
        use_prior: bool,
        dim: int,
    ) -> None:
        self.name = name
        self.settings = settings
        self.meta = meta
        self.use_prior = use_prior
        self.index = VectorIndex(dim)
        self.vectors: dict[str, tuple[str, list[float]]] = {}
        self.by_dog: dict[str, list[str]] = {}
        allowed = (lambda d: d in meta and meta[d].active) if use_prior else (lambda d: True)
        for pid, did, vec in embeddings:
            if allowed(did):
                self.index.add(pid, did, vec)
                self.vectors[pid] = (did, vec)
                self.by_dog.setdefault(did, []).append(pid)

    def rank(
        self, q: Query, geohash: str | None, *, hide: list[str]
    ) -> tuple[list[Any], float, bool, bool]:
        for pid in hide:
            self.index.remove(pid)
        try:
            t0 = time.perf_counter()
            prior = (
                prior_dogs(
                    self.meta,
                    self.settings,
                    scan_breed=q.breed,
                    scan_indie_or_mix=q.indie,
                    scan_geohash=geohash,
                )
                if self.use_prior
                else None
            )
            neighbors = self.index.search(
                q.vector,
                self.settings.search_top_k,
                also_from=prior,
                also_k=self.settings.prior_top_k if prior is not None else 0,
            )
            ranked = aggregate(
                neighbors,
                self.settings,
                scan_breed=q.breed,
                scan_geohash=geohash,
                dog_meta=self.meta,
                prior=prior,
            )
            band = band_for(ranked, self.settings)
            elapsed = time.perf_counter() - t0
        finally:
            for pid in hide:
                did, vec = self.vectors[pid]
                self.index.add(pid, did, vec)
        top_in_prior = bool(ranked) and prior is not None and ranked[0].dog_id in prior
        return ranked, elapsed, band == "high", top_in_prior


def evaluate(variant: Variant, queries: list[Query], meta: dict[str, DogMeta]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    active = {d for d, m in meta.items() if m.active}
    for scenario in ("home", "none", "far"):
        n = top1 = top3 = high_ok = high_bad = open_n = open_top1 = 0
        imp_n = imp_high = leak = 0
        prior_top = 0
        times: list[float] = []
        for q in queries:
            home = meta[q.dog_id].geohash if q.dog_id in meta else None
            if scenario == "home" and not home:
                continue
            geohash = home if scenario == "home" else (None if scenario == "none" else _far(home))
            own = variant.by_dog.get(q.dog_id, [])
            # Re-scan: the dog's other photos stay in the index.
            if q.dog_id in active and len(own) >= 2 and q.photo_id in own:
                ranked, dt, high, tip = variant.rank(q, geohash, hide=[q.photo_id])
                times.append(dt)
                n += 1
                ids = [c.dog_id for c in ranked]
                ok1 = bool(ids) and ids[0] == q.dog_id
                top1 += ok1
                top3 += q.dog_id in ids[:3]
                high_ok += high and ok1
                high_bad += high and not ok1
                prior_top += tip
                leak += any(d not in active for d in ids[:3])
                if _is_open(meta.get(q.dog_id)) or q.indie:
                    open_n += 1
                    open_top1 += ok1
            # Stranger: none of the dog's photos are searchable.
            ranked, dt, high, _tip = variant.rank(q, geohash, hide=list(own))
            imp_n += 1
            imp_high += high
        out[scenario] = {
            "rescans": n,
            "top1": _pct(top1, n),
            "top3": _pct(top3, n),
            "highCorrect": _pct(high_ok, n),
            "highWrong": _pct(high_bad, n),
            "indieMixed": f"{open_top1}/{open_n}",
            "topFromPrior": _pct(prior_top, n),
            "inactiveInTop3": leak,
            "strangers": imp_n,
            "strangerHigh": _pct(imp_high, imp_n),
            "searchRankMsMean": round(1000 * statistics.mean(times), 2) if times else None,
            "searchRankMsP95": round(1000 * _p95(times), 2) if times else None,
        }
    return out


def time_live_meta_reads(db: Any, variant: Variant, queries: list[Query]) -> dict[str, Any]:  # noqa: ANN401, E501
    """What the deployed scan path paid: one sequential get() per candidate dog."""
    samples: list[float] = []
    reads = 0
    for q in queries[:TIMED_LIVE_READS]:
        neighbors = variant.index.search(q.vector, variant.settings.search_top_k)
        ids = list({n.dog_id for n in neighbors})
        t0 = time.perf_counter()
        for dog_id in ids:
            db.collection("dogs").document(dog_id).get(field_paths=["status"])
        samples.append(time.perf_counter() - t0)
        reads += len(ids)
    return {
        "scans": len(samples),
        "firestoreReads": reads,
        "msMean": round(1000 * statistics.mean(samples), 1) if samples else None,
        "msP95": round(1000 * _p95(samples), 1) if samples else None,
    }


def _pct(a: int, n: int) -> float | None:
    return round(100.0 * a / n, 1) if n else None


def _p95(values: list[float]) -> float:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(0.95 * len(ordered)))]


def run(settings: Settings) -> dict[str, Any]:
    from firebase_admin import firestore

    from app.admin.firebase import FirebaseAdminStore
    from app.admin.store import InMemoryAdminStore
    from app.pipeline.real import RealPipeline
    from app.pipeline.registry import build_breed, build_detector, build_embedder

    started = time.perf_counter()
    deny_firestore_writes()
    FirebaseAdminStore(settings)  # initialises the Admin SDK app
    db = firestore.client()

    embedder = build_embedder(settings.active_embedder)
    pipeline = RealPipeline(
        settings,
        build_detector(settings.active_detector),
        embedder,
        build_breed(settings.active_breed),
        VectorIndex(embedder.dim),
        InMemoryAdminStore(),  # never used for I/O here
    )

    gallery = load(db, embedder.model_id)
    built = build_queries(pipeline, gallery, settings)
    queries: list[Query] = built["queries"]
    meta: dict[str, DogMeta] = gallery["meta"]

    # As deployed: every dog searchable, meta only for dogs whose doc exists,
    # nothing reads the status.
    before_meta = {d: replace(m, active=True) for d, m in meta.items()}
    before = Variant(
        "before", settings, gallery["embeddings"], before_meta, use_prior=False, dim=embedder.dim
    )
    results: dict[str, Any] = {"before": evaluate(before, queries, meta)}
    for w in GRID_W:
        for floor in GRID_FLOOR:
            s = settings.model_copy(update={"w_prior": w, "prior_floor": floor})
            v = Variant(
                f"after w={w} floor={floor}",
                s,
                gallery["embeddings"],
                meta,
                use_prior=True,
                dim=embedder.dim,
            )
            results[v.name] = evaluate(v, queries, meta)

    live = time_live_meta_reads(db, before, queries)
    wall = time.perf_counter() - started
    return {
        "counts": gallery["counts"],
        "queries": len(queries),
        "queryDogs": len({q.dog_id for q in queries}),
        "skipped": built["skipped"],
        "embedPerPhotoS": built["embedS"],
        "dogMetaStreamS": gallery["metaStreamS"],
        "beforeLiveMetaReads": live,
        "settings": {
            "w_breed": settings.w_breed,
            "w_geo": settings.w_geo,
            "geo_near_km": settings.geo_near_km,
            "search_top_k": settings.search_top_k,
            "prior_top_k": settings.prior_top_k,
            "band_high": settings.band_high,
        },
        "results": results,
        "wallS": round(wall, 1),
    }
