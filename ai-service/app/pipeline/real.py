"""RealPipeline — composes the stages into the two entry points (F-010-T4/T5).

    analyze:  decode -> detect -> gate/crop -> embed -> (breed) -> search -> rank -> band
    index:    fetch -> decode -> detect -> gate/crop -> embed -> write -> add -> first-photo breed

Breed is degraded gracefully: a breed-stage exception omits the breed block (scan)
or skips the breedEstimate write (index) and logs ERROR — it never fails identity
(docs/03-ai/identification-pipeline.md#failure--edge-behavior-normative).
"""

from __future__ import annotations

import base64
import logging
import threading
from collections import defaultdict
from collections.abc import Callable
from concurrent.futures import Future, ThreadPoolExecutor, wait
from dataclasses import dataclass
from time import monotonic
from typing import TYPE_CHECKING, TypeVar

from app.admin.store import AdminStore
from app.api.schemas import (
    AnalyzeResponse,
    AreaScore,
    Breed,
    BreedResponse,
    Confirmation,
    DeleteResponse,
    Detection,
    IndexResponse,
    Quality,
    TopGuess,
)
from app.config import Settings
from app.cpu_policy import ScanCpu, ScanPlan
from app.errors import InvalidImage, LowQuality, NoDogDetected, NotFound, PipelineError
from app.logging_config import StageTimer, log_request_summary
from app.pipeline.base import ModelIds, canonical_storage_path, decode_image
from app.pipeline.breed import BreedClassifier, estimate_breed, probs_with_dog_mass
from app.pipeline.client_detection import ClientDetection
from app.pipeline.confirmations import (
    ConfirmationRecord,
    encode_crop,
    learned_key,
    learned_vector,
    needs_embedding,
    new_scan_id,
    pack_vector,
    receipt_area,
    receipt_rows,
    scan_breed_agreement,
    sha256_hex,
    unpack_vector,
)
from app.pipeline.detection import Detector, RawDetection
from app.pipeline.embedding import Embedder
from app.pipeline.gate import gate, gate_client_box
from app.pipeline.geo import neighbourhood
from app.pipeline.ranking import (
    BreedGuess,
    DogMeta,
    aggregate,
    area_dogs,
    breed_gate,
    build_match,
    collapse_duplicates,
    prior_dogs,
    separation,
)
from app.search.index import VectorIndex
from app.search.sync import DogChange, PhotoChange, SyncStats, WatchHandle

if TYPE_CHECKING:
    import numpy as np
    from PIL.Image import Image

    from app.api.schemas import Match

T = TypeVar("T")

logger = logging.getLogger("pawid")


@dataclass(frozen=True)
class _ClientGate:
    """A phone's box that passed the gate and the dog-mass check (ADR-0025)."""

    crop: Image
    quality: Quality
    primary: RawDetection
    raw_probs: dict[int, float]


class RealPipeline:
    """The production pipeline: real models + a live FAISS index."""

    def __init__(
        self,
        settings: Settings,
        detector: Detector,
        embedder: Embedder,
        breed: BreedClassifier,
        index: VectorIndex,
        store: AdminStore,
        cpu: ScanCpu | None = None,
    ) -> None:
        self._settings = settings
        # How many cores a scan may use, and whether breed and embed run side by
        # side (ADR-0034). None, or scan_threads 0, is the plain sequential path.
        self._cpu = cpu or ScanCpu(settings)
        self._side: ThreadPoolExecutor | None = None
        self._detector = detector
        self._embedder = embedder
        self._breed = breed
        self._index = index
        self._store = store
        # Wall-clock of the last full rebuild. Set on every rebuild_index(),
        # including the one at startup (BUG-010).
        self._index_built_at = monotonic()
        # dogId -> ranking meta, read with every rebuild (ADR-0029): no Firestore
        # read on the scan path, and the archived filter in one place.
        self._dog_meta: dict[str, DogMeta] = {}
        # Every active-model vector Firestore holds, active dog or not, so a dog
        # coming back from the archive (or whose document arrives after its photo)
        # goes into FAISS without another read (ADR-0032).
        self._vectors: dict[str, tuple[str, list[float]]] = {}
        # Learned photos (ADR-0036): confId -> (dogId, createdAt, vector), every
        # approved "yes" with a vector for the active model. The newest
        # ``learned_per_dog`` of each dog are in ``_vectors`` under ``c:<confId>``.
        self._learned: dict[str, tuple[str, float, list[float]]] = {}
        # Confirmations queued for or being embedded, and the one worker thread.
        self._learning: set[str] = set()
        self._learn_pool: ThreadPoolExecutor | None = None
        self._learn_futures: list[Future[None]] = []
        # Pets whose "Show on map" is on (ADR-0038); None = not known.
        self._pinned_pets: set[str] | None = None
        # Guards the index, the meta and the vectors: the listener applies
        # changes from its own thread while scans search (ADR-0032).
        self._lock = threading.RLock()
        # One rebuild at a time, and what changed while it was reading: applied
        # again on top of it, or the older read would undo it until the next one.
        self._rebuilding = threading.Lock()
        self._meanwhile: list[Callable[[], object]] | None = None
        self._watch: WatchHandle | None = None
        self._watch_started_at: float | None = None
        # The listener-mode safety-net rebuild, off the scan path.
        self._refresh: threading.Thread | None = None
        self._refresh_tried_at = float("-inf")
        self.sync = SyncStats()

    @property
    def index_size(self) -> int:
        return self._index.size

    @property
    def model_ids(self) -> ModelIds:
        return ModelIds(self._detector.model_id, self._embedder.model_id, self._breed.model_id)

    def _photos_of(self, dog_ids: set[str]) -> dict[str, list[list[float]]]:
        """The held vectors of these dogs (call under ``self._lock``)."""
        out: dict[str, list[list[float]]] = defaultdict(list)
        for dog_id, vector in self._vectors.values():
            if dog_id in dog_ids:
                out[dog_id].append(vector)
        return dict(out)

    def rebuild_index(self, *, unless_newer_than: float | None = None) -> None:
        """Rebuild the index from every active-model vector in Firestore.

        Only photos of dogs that exist and are active go in: an archived dog, or
        one whose document is gone (deleted, or mid-purge), is never a match
        (ADR-0029). The dog meta read here also feeds ranking, so a scan reads
        nothing from Firestore. ``unless_newer_than``: skip it when another scan's
        rebuild finished after that time, while this one waited its turn.
        """
        with self._rebuilding:
            if unless_newer_than is not None and self._index_built_at > unless_newer_than:
                return
            with self._lock:
                self._meanwhile = []
            try:
                self._rebuild()
            finally:
                with self._lock:
                    self._meanwhile = None

    def _also_after_rebuild(self, change: Callable[[], object]) -> None:
        """Call under the lock, with a change to the index just being made."""
        if self._meanwhile is not None:
            self._meanwhile.append(change)

    def _rebuild(self) -> None:
        meta = dict(self._store.iter_dog_meta())
        vectors = {
            photo_id: (dog_id, list(vector))
            for photo_id, dog_id, vector in self._store.iter_active_embeddings(
                self._embedder.model_id
            )
        }
        learned, to_embed = self._read_learned()
        listen = self._settings.index_listen
        pins = None if listen else self._read_pinned_pets()
        with self._lock:
            self._dog_meta = meta
            if not listen:
                self._pinned_pets = pins
            self._learned = learned
            vectors.update(self._capped_learned(learned))
            self._vectors = vectors
            self._index.rebuild(
                (photo_id, dog_id, vector)
                for photo_id, (dog_id, vector) in vectors.items()
                if dog_id in meta and meta[dog_id].active
            )
            self._index_built_at = monotonic()
            meanwhile, self._meanwhile = self._meanwhile or [], None
            for change in meanwhile:
                change()
        self.sync.record_full_read(len(meta) + len(vectors) + len(pins or ()))
        for record in to_embed:
            self._queue_learning(record)

    # -- learned photos (ADR-0036) --------------------------------------------

    def _read_learned(
        self,
    ) -> tuple[dict[str, tuple[str, float, list[float]]], list[ConfirmationRecord]]:
        """Every approved "yes" with a vector for the active model, and the ones
        this model has not looked at yet. A failed read keeps what is held: the
        registrations still rebuild, and learning retries on the next one."""
        iterate = getattr(self._store, "iter_learned_confirmations", None)
        if not self._settings.learn_confirmations or iterate is None:
            return {}, []
        model = self._embedder.model_id
        learned: dict[str, tuple[str, float, list[float]]] = {}
        to_embed: list[ConfirmationRecord] = []
        try:
            for record in iterate():
                vector = learned_vector(record.learned, model)
                if vector is not None:
                    learned[record.conf_id] = (record.dog_id, record.created_at, vector)
                elif needs_embedding(record.learned, model):
                    to_embed.append(record)
        except Exception:  # never let learned photos stop a rebuild
            logger.exception("reading learned photos failed; keeping the ones held")
            with self._lock:
                return dict(self._learned), []
        return learned, to_embed

    def _capped_learned(
        self, learned: dict[str, tuple[str, float, list[float]]], dog_ids: set[str] | None = None
    ) -> dict[str, tuple[str, list[float]]]:
        """The newest ``learned_per_dog`` learned vectors of each dog (or of
        ``dog_ids``), as gallery entries keyed ``c:<confId>``."""
        by_dog: dict[str, list[tuple[float, str, list[float]]]] = defaultdict(list)
        for conf_id, (dog_id, created_at, vector) in learned.items():
            if dog_ids is None or dog_id in dog_ids:
                by_dog[dog_id].append((created_at, conf_id, vector))
        out: dict[str, tuple[str, list[float]]] = {}
        for dog_id, rows in by_dog.items():
            rows.sort(key=lambda row: (row[0], row[1]), reverse=True)
            for _created, conf_id, vector in rows[: self._settings.learned_per_dog]:
                out[learned_key(conf_id)] = (dog_id, vector)
        return out

    def _recap(self, dog_ids: set[str]) -> None:
        """Re-apply the cap to these dogs' learned photos (call under the lock):
        the newest N in the gallery and, for an active dog, in FAISS."""
        keep = self._capped_learned(self._learned, dog_ids)
        for key, (dog_id, _vector) in list(self._vectors.items()):
            if dog_id in dog_ids and key.startswith("c:") and key not in keep:
                del self._vectors[key]
                self._index.remove(key)
        for key, (dog_id, vector) in keep.items():
            if key in self._vectors:
                continue
            self._vectors[key] = (dog_id, vector)
            meta = self._dog_meta.get(dog_id)
            if meta is not None and meta.active:
                self._index.add(key, dog_id, vector)

    def apply_confirmation_changes(self, records: list[ConfirmationRecord]) -> None:
        """Apply approved-"yes" documents the listener saw: a vector for the
        active model comes in (within the cap), a deleted one or one without a
        vector goes, and one this model has not seen is queued for embedding."""
        if not self._settings.learn_confirmations:
            return
        model = self._embedder.model_id
        to_embed: list[ConfirmationRecord] = []
        with self._lock:
            self._also_after_rebuild(lambda: self.apply_confirmation_changes(records))
            touched: set[str] = set()
            for record in records:
                vector = None if record.removed else learned_vector(record.learned, model)
                old = self._learned.pop(record.conf_id, None)
                if old is not None:
                    touched.add(old[0])
                    key = learned_key(record.conf_id)
                    self._vectors.pop(key, None)
                    self._index.remove(key)
                if vector is not None:
                    self._learned[record.conf_id] = (record.dog_id, record.created_at, vector)
                    touched.add(record.dog_id)
                elif not record.removed and needs_embedding(record.learned, model):
                    to_embed.append(record)
            self._recap(touched)
        for record in to_embed:
            self._queue_learning(record)
        self.sync.record_changes(len(records))

    def _queue_learning(self, record: ConfirmationRecord) -> None:
        """Embed this confirmation on the learn thread, once at a time per id.
        A failure is logged and retried by the next rebuild."""
        with self._lock:
            if record.conf_id in self._learning:
                return
            self._learning.add(record.conf_id)
            if self._learn_pool is None:
                self._learn_pool = ThreadPoolExecutor(1, thread_name_prefix="learn")
            self._learn_futures = [f for f in self._learn_futures if not f.done()]
            self._learn_futures.append(self._learn_pool.submit(self._learn_one, record))

    def wait_learning(self, timeout: float | None = None) -> None:
        """Block until every queued embedding is done (tests, and shutdown)."""
        with self._lock:
            futures = list(self._learn_futures)
        wait(futures, timeout=timeout)

    def _learn_one(self, record: ConfirmationRecord) -> None:
        try:
            self._learn(record)
        except Exception:  # retried by the next rebuild
            logger.exception(
                "confirmation learning failed",
                extra={"dogId": record.dog_id, "confirmationId": record.conf_id},
            )
        finally:
            with self._lock:
                self._learning.discard(record.conf_id)

    def _learn(self, record: ConfirmationRecord) -> None:
        """Hash check, embed, dedupe, then write ``learned`` in a transaction
        (first writer wins) and hold what was stored (ADR-0036 § 4)."""
        store = self._store
        model = self._embedder.model_id
        crop = record.crop if record.crop is not None else store.confirmation_crop(record.conf_id)
        expected = store.receipt_crop_sha(record.conf_id)
        reason: str | None = None
        vector: list[float] | None = None
        if not crop:
            reason = "bad_image"
        elif expected is not None and sha256_hex(crop) != expected:
            reason = "crop_mismatch"
        else:
            try:
                image = decode_image(crop)
            except InvalidImage:
                reason = "bad_image"
            else:
                self._plan()
                # Through float32, exactly as it will be stored and read back.
                vector = unpack_vector(pack_vector(self._embedder.embed(image)))
                with self._lock:
                    others = self._photos_of({record.dog_id}).get(record.dog_id, [])
                if others:
                    import numpy as np

                    best = float(np.max(np.asarray(others, dtype="float32") @ np.asarray(vector)))
                    if best >= self._settings.learned_duplicate_cosine:
                        reason, vector = "duplicate", None
        learned: dict[str, object] = (
            {"vector": pack_vector(vector), "modelId": model}
            if vector is not None
            else {"skipped": reason, "modelId": model}
        )
        stored = store.write_confirmation_learned(record.conf_id, learned)
        if stored is None:  # deleted, or no longer an approved yes
            return
        held = learned_vector(stored, model)
        log = {"dogId": record.dog_id, "confirmationId": record.conf_id}
        if held is None:
            logger.info("confirmation skipped", extra={**log, "reason": stored.get("skipped")})
            return
        with self._lock:
            self._learned[record.conf_id] = (record.dog_id, record.created_at, held)
            self._recap({record.dog_id})
        logger.info("confirmation learned", extra=log)

    # -- keeping in step with Firestore (ADR-0032) ----------------------------

    def start_listening(self) -> bool:
        """Open the Firestore listeners, if this store can and settings allow.

        Returns whether listening is now on. A failure to open them leaves the
        TTL rebuild in charge, exactly the pre-ADR-0032 behaviour.
        """
        if not self._settings.index_listen:
            return False
        watch_index = getattr(self._store, "watch_index", None)
        if watch_index is None:
            return False
        if self._watch is not None:
            self._watch.close()
            self._watch = None
        self._watch_started_at = monotonic()
        with self._lock:
            self._pinned_pets = None  # until this listener's first snapshot
        try:
            extra: dict[str, object] = {}
            if self._settings.learn_confirmations and hasattr(
                self._store, "iter_learned_confirmations"
            ):
                extra["on_confirmations"] = self.apply_confirmation_changes
            if hasattr(self._store, "iter_pinned_pets"):
                extra["on_pinned_pets"] = self.apply_pinned_pets
            self._watch = watch_index(
                self._embedder.model_id,
                on_photos=self.apply_photo_changes,
                on_dogs=self.apply_dog_changes,
                stats=self.sync,
                **extra,
            )
        except Exception:  # never let a listener stop the service from serving
            logger.exception("index listener failed to start; TTL rebuild stays in charge")
            return False
        self.sync.listen_starts += 1
        logger.info("index listener started", extra={"listenStarts": self.sync.listen_starts})
        return True

    def stop_listening(self) -> None:
        if self._watch is not None:
            self._watch.close()
            self._watch = None

    @property
    def listening(self) -> bool:
        return self._watch is not None and self._watch.alive()

    def apply_photo_changes(self, changes: list[PhotoChange]) -> None:
        """Apply photo documents the listener saw added, changed or removed."""
        with self._lock:
            self._also_after_rebuild(lambda: self.apply_photo_changes(changes))
            for change in changes:
                if change.vector is None:
                    self._vectors.pop(change.photo_id, None)
                    self._index.remove(change.photo_id)
                    continue
                self._vectors[change.photo_id] = (change.dog_id, list(change.vector))
                meta = self._dog_meta.get(change.dog_id)
                if meta is not None and meta.active:
                    self._index.add(change.photo_id, change.dog_id, change.vector)
                else:
                    self._index.remove(change.photo_id)
        self.sync.record_changes(len(changes))

    def apply_dog_changes(self, changes: list[DogChange]) -> None:
        """Apply dog documents the listener saw: an archived or deleted dog
        leaves FAISS, a new or restored one comes in with the vectors held."""
        with self._lock:
            self._also_after_rebuild(lambda: self.apply_dog_changes(changes))
            for change in changes:
                if change.meta is None:
                    self._dog_meta.pop(change.dog_id, None)
                    self._index.remove_dog(change.dog_id)
                    continue
                self._dog_meta[change.dog_id] = change.meta
                if change.meta.active:
                    for photo_id, (dog_id, vector) in self._vectors.items():
                        if dog_id == change.dog_id:
                            self._index.add(photo_id, dog_id, vector)
                else:
                    self._index.remove_dog(change.dog_id)
        self.sync.record_changes(len(changes))

    def _reconcile_index(self) -> None:
        """Re-read the index from Firestore if it is older than the TTL (BUG-010).

        The index is process-local and Cloud Run runs up to ten instances, but
        ``rebuild_index()`` was called from exactly one place — the lifespan
        startup path — and nothing else ever reconciled. That has two faces. The
        visible one is a *ghost match*: a dog deleted from Firestore and Storage
        still returned ``band: high`` from an instance that had it cached. The
        dangerous one is the inverse and does not self-correct — a dog
        registered through instance A is invisible to every other instance until
        that instance restarts, which presents as recognition that works
        sometimes, the single hardest symptom to attribute correctly.

        Firestore remains canonical ([ADR-0007]); this is what keeps the derived
        copy actually derived. It is a *bound* on staleness, not a fix for the
        architecture — the real fix is a shared index, and this buys the time to
        design one rather than shipping the flakiness meanwhile.
        """
        ttl = self._settings.index_ttl_seconds
        background = False
        if self._settings.index_listen:
            if self.listening:
                # The listener keeps the copy fresh; the full read is only the
                # safety net (ADR-0032), so no scan waits for it: it runs on its
                # own thread (it cost the first scan after each quiet 6 h ~1 s).
                ttl = self._settings.index_listen_ttl_seconds
                background = True
            elif (
                self._watch_started_at is None
                or monotonic() - self._watch_started_at >= self._settings.index_listen_retry_seconds
            ):
                # Closed for good (the client gives up on errors it cannot
                # recover from): reopen it, and rebuild meanwhile on the short TTL.
                self.start_listening()
        if ttl <= 0:
            return
        built_at = self._index_built_at
        age = monotonic() - built_at
        if age < ttl:
            return
        if background:
            self._rebuild_in_background(age)
            return
        before = self._index.size
        self.rebuild_index(unless_newer_than=built_at)
        if before != self._index.size:
            logger.info(
                "index reconciled from Firestore",
                extra={"ageSec": int(age), "sizeBefore": before, "sizeAfter": self._index.size},
            )

    def _rebuild_in_background(self, age: float) -> None:
        """Start the safety-net rebuild on a daemon thread, at most one at a time
        and at most once per ``index_listen_retry_seconds`` if it keeps failing.
        The scan that noticed goes on with the listener-fresh copy."""
        with self._lock:
            now = monotonic()
            if self._refresh is not None and self._refresh.is_alive():
                return
            if now - self._refresh_tried_at < self._settings.index_listen_retry_seconds:
                return
            self._refresh_tried_at = now

            def run() -> None:
                before = self._index.size
                try:
                    self.rebuild_index()
                except Exception:  # the listener copy keeps serving meanwhile
                    logger.exception("background index rebuild failed; will retry")
                    return
                logger.info(
                    "index safety-net rebuild",
                    extra={"ageSec": int(age), "sizeBefore": before, "sizeAfter": self._index.size},
                )

            self._refresh = threading.Thread(target=run, name="index-refresh", daemon=True)
            self._refresh.start()

    # -- entry points ---------------------------------------------------------

    def analyze(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
        pick: bool = False,
    ) -> AnalyzeResponse:
        timer = StageTimer()
        plan = self._plan()
        image = decode_image(image_bytes)

        # Side by side (ADR-0034): the phone's crop is embedded while the breed
        # pass checks it; a rejected box throws that vector away.
        early: Future[np.ndarray] | None = None

        def embed_early(crop: Image) -> None:
            nonlocal early
            if plan.parallel:
                early = self._on_side(plan, lambda: self._embed_timed(crop, timer))

        # The phone's box first (ADR-0025): accepted, it saves the detector run
        # and the breed pass that checked it doubles as the breed stage. Any doubt
        # falls through to the server detector, exactly the pre-ADR-0025 path.
        client_box = "absent"
        accepted: _ClientGate | None = None
        if client_detection is not None:
            if self._settings.trust_client_detection:
                accepted, client_box = self._client_gate(
                    image, client_detection, timer, on_crop=embed_early
                )
            else:
                client_box = "disabled"

        if accepted is not None:
            crop, quality, primary = accepted.crop, accepted.quality, accepted.primary
        else:
            if early is not None:
                early.exception()  # still running on the box we turned down: let it end
                early = None
            with timer("detect"):
                detections = self._detector.detect(image)
            crop, quality, primary = gate(image, detections, self._settings)  # may raise typed 422

        if accepted is not None:
            vector = early.result() if early is not None else self._embed_timed(crop, timer)
            breed_block = self._breed_from_raw(accepted.raw_probs)
        elif plan.parallel:
            side = self._on_side(plan, lambda: self._safe_breed(crop, timer))
            vector = self._embed_timed(crop, timer)
            breed_block = side.result()
        else:
            vector = self._embed_timed(crop, timer)
            breed_block = self._safe_breed(crop, timer)

        scan_breed = _scan_breed(breed_block)
        with timer("search"):
            # Bound how stale this instance's view of the gallery can be before
            # searching it (BUG-010).
            self._reconcile_index()
            # The listener thread writes the index and meta (ADR-0032); hold the
            # lock across search + ranking so one scan sees one consistent copy.
            with self._lock:
                # Area + breed first (ADR-0029): those dogs are always considered,
                # the global top-k is the fallback to the whole index.
                prior = prior_dogs(
                    self._dog_meta,
                    self._settings,
                    scan_breed=scan_breed,
                    scan_indie_or_mix=breed_block is not None and breed_block.indie_or_mix,
                    scan_geohash=geohash,
                )
                neighbors = self._index.search(
                    vector.tolist(),
                    self._settings.search_top_k,
                    also_from=prior,
                    also_k=self._settings.prior_top_k,
                )
                meta_view = dict(self._dog_meta)
        with timer("rank"):
            ranked = aggregate(
                neighbors,
                self._settings,
                scan_breed=scan_breed,
                scan_geohash=geohash,
                dog_meta=meta_view,
                prior=prior,
            )
            # ADR-0035: plainly another breed out, a dog registered twice once,
            # then the band on what is left.
            ranked, removed = breed_gate(
                ranked,
                self._settings,
                scan_breed=scan_breed,
                scan_indie_or_mix=breed_block is not None and breed_block.indie_or_mix,
                dog_meta=meta_view,
            )
            with self._lock:
                photos = self._photos_of({c.dog_id for c in ranked})
            ranked, merged = collapse_duplicates(ranked, photos, self._settings)
            match = build_match(ranked, self._settings)
            scan_open = breed_block is not None and breed_block.indie_or_mix
            for candidate in match.candidates:
                candidate.breed_agreement = scan_breed_agreement(
                    scan_breed, scan_open, meta_view.get(candidate.dog_id)
                )
            scan_id = new_scan_id()
            if pick:
                self._add_area(
                    match, vector, geohash, uid, scan_id, scan_breed, scan_open, meta_view
                )
        confirmation = (
            self._write_receipt(uid, match, breed_block, crop, scan_id, pick=pick) if uid else None
        )
        for removal in removed:
            logger.info(
                "breed gate removed",
                extra={
                    "dogId": removal.dog_id,
                    "scanBreed": removal.scan_breed,
                    "scanConfidence": removal.scan_confidence,
                    "dogBreed": removal.dog_breed,
                    "dogConfidence": removal.dog_confidence,
                    "overlap": removal.overlap,
                    "score": removal.score,
                },
            )

        detection = Detection(
            found=True,
            bbox=list(primary.bbox),
            quality=quality,
            source="client" if accepted is not None else "server",
        )
        # Logged from `ranked` (uncapped), not `match.candidates` (capped at 3) --
        # the margin here is the true ranked margin. Historically this mattered far
        # more: build_match() used to empty candidates on a "low" band, silently
        # zeroing topScore/margin for exactly the cases most worth inspecting
        # (ADR-0019 ended that, but reading from `ranked` is still the honest source).
        top_score = ranked[0].score if ranked else 0.0
        margin = top_score - (ranked[1].score if len(ranked) > 1 else 0.0)
        sep = separation(ranked, self._settings)
        log_request_summary(
            route="/v1/analyze",
            elapsedMs=timer.elapsed_ms,
            stages=timer.stages,
            gate="pass",
            band=match.band,
            topScore=round(top_score, 4),
            margin=round(margin, 4),
            # The two numbers that explain a band (ADR-0019). `separation: null`
            # means the gallery was too small to characterise, so the absolute
            # thresholds decided alone — worth seeing in the logs, not inferring.
            separation=None if sep is None else round(sep, 4),
            candidates=len(ranked),
            # Who the scan put first, so a test can be read back from the log
            # (dogIds only, ADR-0035), and what the gate and the collapse did.
            top=[[c.dog_id, c.score] for c in ranked[:3]],
            breedGate="off" if not self._settings.breed_gate else len(removed),
            duplicates=len(merged),
            geo="sent" if geohash else "absent",
            # How many dogs the scan checked first (null: no area or breed), and
            # whether the top candidate came from them (ADR-0029).
            prior=None if prior is None else len(prior),
            topInPrior=bool(ranked) and prior is not None and ranked[0].dog_id in prior,
            breed="omitted" if breed_block is None else "ok",
            # "accepted", "absent", "disabled", or why the phone's box was not
            # used ("gate:too_blurry", "low_dog_mass", ...): how often the two
            # detectors disagree is the number that tunes client_box_min_dog_mass.
            clientBox=client_box,
            # Whether the app may ask "Is this <dog>?" (ADR-0036).
            receipt=confirmation is not None,
            # How many area dogs a pick could choose from (null: not a pick scan,
            # or no area), never which (ADR-0038).
            area=None if match.area_scores is None else len(match.area_scores),
            areaTruncated=bool(match.area_truncated),
            pipelineVersion=self._settings.pipeline_version,
        )
        return AnalyzeResponse(
            detection=detection,
            breed=breed_block,
            match=match,
            pipelineVersion=self._settings.pipeline_version,
            modelId=self._embedder.model_id if pick else None,
            confirmation=confirmation,
        )

    def analyze_area(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
    ) -> AnalyzeResponse:
        """A pick=2 scan (ADR-0044): no visual ranking at all. The photo is checked
        for a dog and cropped exactly as any scan (that crop is the label a pick may
        teach with, ADR-0036); then nothing is embedded, classified or searched. The
        receipt lists the area's dogs, every one of them unscored, so the rules take
        a pick of any of them; the app ranks by distance itself. The answer carries
        no breed, no match and no score."""
        timer = StageTimer()
        image = decode_image(image_bytes)
        client_box = "absent"
        accepted: _ClientGate | None = None
        if client_detection is not None:
            if self._settings.trust_client_detection:
                accepted, client_box = self._client_gate(image, client_detection, timer)
            else:
                client_box = "disabled"
        if accepted is not None:
            crop, quality, primary = accepted.crop, accepted.quality, accepted.primary
        else:
            with timer("detect"):
                detections = self._detector.detect(image)
            crop, quality, primary = gate(image, detections, self._settings)  # may raise typed 422

        scan_id = new_scan_id()
        cells = neighbourhood(geohash)
        area: list[str] = []
        truncated = False
        if cells is not None:
            with self._lock:
                meta_view = dict(self._dog_meta)
            area, truncated = area_dogs(
                meta_view,
                cells,
                uid=uid,
                pinned_pets=self._pets_on_map(),
                cap=self._settings.area_pick_cap,
                salt=scan_id,
            )
        confirmation = self._write_area_receipt(uid, area, crop, scan_id) if uid else None
        log_request_summary(
            route="/v1/analyze",
            elapsedMs=timer.elapsed_ms,
            stages=timer.stages,
            gate="pass",
            mode="area",
            geo="sent" if geohash else "absent",
            clientBox=client_box,
            receipt=confirmation is not None,
            # How many dogs a pick may name, never which (ADR-0038).
            area=None if cells is None else len(area),
            areaTruncated=truncated,
            pipelineVersion=self._settings.pipeline_version,
        )
        return AnalyzeResponse(
            detection=Detection(
                found=True,
                bbox=list(primary.bbox),
                quality=quality,
                source="client" if accepted is not None else "server",
            ),
            match=None,
            pipelineVersion=self._settings.pipeline_version,
            confirmation=confirmation,
        )

    def _write_area_receipt(
        self, uid: str, area: list[str], crop: Image, scan_id: str
    ) -> Confirmation | None:
        """The receipt of a pick=2 scan (ADR-0044): round 6's keys with every AI
        value empty, so a pick is checked by the same rules. Written even when no
        dog lives around: "None of these", your own dog and a dog you met still
        need it."""
        write = getattr(self._store, "write_scan_receipt", None)
        if write is None:
            return None
        settings = self._settings
        try:
            jpeg = encode_crop(
                crop, settings.confirmation_crop_long_side, settings.confirmation_crop_max_bytes
            )
            write(
                scan_id,
                {
                    "uid": uid,
                    "mode": "area",
                    "rows": {},
                    "area": {d: {"score": None, "breedAgreement": None} for d in sorted(area)},
                    "topDogId": None,
                    "topScore": None,
                    "modelId": None,
                    "breedTop3": [],
                    "pipelineVersion": settings.pipeline_version,
                    "cropSha256": sha256_hex(jpeg),
                },
                timeout=settings.receipt_timeout_seconds,
                ttl_hours=settings.receipt_ttl_hours,
            )
        except Exception:  # the scan never fails because of a receipt
            logger.warning("area receipt not written; no label", exc_info=True)
            return None
        return Confirmation(scanId=scan_id, crop=base64.b64encode(jpeg).decode("ascii"))

    def _add_area(
        self,
        match: Match,
        vector: np.ndarray,
        geohash: str | None,
        uid: str | None,
        scan_id: str,
        scan_breed: list[BreedGuess],
        scan_open: bool,
        dog_meta: dict[str, DogMeta],
    ) -> None:
        """Give a pick=1 match every dog of its area with its raw score, and the
        service's guess (ADR-0038). The scan's place is only ever a geohash-5 cell:
        a longer one is cut to it."""
        cells = neighbourhood(geohash)
        if cells is not None:
            ids, truncated = area_dogs(
                dog_meta,
                cells,
                uid=uid,
                pinned_pets=self._pets_on_map(),
                cap=self._settings.area_cap,
                salt=scan_id,
            )
            with self._lock:
                photos = self._photos_of(set(ids))
            match.area_scores = [
                AreaScore(
                    dogId=dog_id,
                    score=_best_cosine(vector, photos.get(dog_id)),
                    breedAgreement=scan_breed_agreement(
                        scan_breed, scan_open, dog_meta.get(dog_id)
                    ),
                )
                for dog_id in sorted(ids)
            ]
            match.area_truncated = truncated or None
        if match.candidates:
            first = match.candidates[0]
            match.top = TopGuess(dogId=first.dog_id, score=first.score)
            return
        scored = [a for a in match.area_scores or [] if a.score is not None]
        if scored:
            best = max(scored, key=lambda a: a.score or 0.0)
            match.top = TopGuess(dogId=best.dog_id, score=best.score or 0.0)

    def _pets_on_map(self) -> set[str] | None:
        """Pets whose pin is on, or None when that isn't known right now: no
        listener (or a dead one) where the pins come from it, or a failed read."""
        if self._settings.index_listen and not self.listening:
            return None
        with self._lock:
            return self._pinned_pets

    def apply_pinned_pets(self, dog_ids: set[str]) -> None:
        """The pets with their pin on, as the listener now sees them (ADR-0038)."""
        with self._lock:
            self._pinned_pets = set(dog_ids)

    def _read_pinned_pets(self) -> set[str] | None:
        """For a service without listeners (Modal), with each rebuild. Where there
        is a listener only it sets the pins: a slow rebuild must not bring back a
        pin that was turned off meanwhile."""
        iterate = getattr(self._store, "iter_pinned_pets", None)
        if iterate is None:
            return None
        try:
            return set(iterate())
        except Exception:  # unknown pins leave other people's pets out
            logger.exception("reading pet pins failed; leaving other people's pets out")
            return None

    def _write_receipt(
        self,
        uid: str,
        match: Match,
        breed_block: Breed | None,
        crop: Image,
        scan_id: str,
        *,
        pick: bool = False,
    ) -> Confirmation | None:
        """Record what this scan returned (scanReceipts, ADR-0036 § 1) and hand
        the app the crop it may confirm. Nothing to confirm, a store without
        receipts, or a failed or slow write: no confirmation, and the scan
        answers as before. A pick=1 scan also records its area, guess and model
        (ADR-0038)."""
        write = getattr(self._store, "write_scan_receipt", None)
        if write is None or not (match.candidates or match.area_scores):
            return None
        settings = self._settings
        picking: dict[str, object] = {}
        if pick:
            picking = {
                "area": receipt_area(match.area_scores or []),
                "topDogId": match.top.dog_id if match.top else None,
                "topScore": match.top.score if match.top else None,
                "modelId": self._embedder.model_id,
            }
        try:
            jpeg = encode_crop(
                crop, settings.confirmation_crop_long_side, settings.confirmation_crop_max_bytes
            )
            write(
                scan_id,
                {
                    "uid": uid,
                    "rows": receipt_rows(match.candidates),
                    **picking,
                    "breedTop3": [
                        {"label": g.label, "confidence": g.confidence}
                        for g in (breed_block.top if breed_block is not None else [])
                    ],
                    "pipelineVersion": settings.pipeline_version,
                    "cropSha256": sha256_hex(jpeg),
                },
                timeout=settings.receipt_timeout_seconds,
                ttl_hours=settings.receipt_ttl_hours,
            )
        except Exception:  # the scan never fails because of a receipt
            logger.warning("scan receipt not written; not asking", exc_info=True)
            return None
        return Confirmation(scanId=scan_id, crop=base64.b64encode(jpeg).decode("ascii"))

    def breed_from_photos(self, images: list[bytes]) -> BreedResponse:
        """Estimate one breed from N photos of the same dog (F-009 registration path).

        Runs detect -> gate -> crop -> classifier per photo and averages the raw
        class distributions before the display mapping and the Indie heuristic.

        Averaging the *probability vectors* rather than voting on per-photo
        labels is the point of taking several photos: a classifier that has never
        seen a Pariah dog produces a differently-wrong guess from each angle, and
        the shared mass across those guesses is the part that carries signal. It
        is also what feeds the Indie heuristic honestly — a flat *average*
        distribution is exactly the evidence that says "not any one purebred",
        whereas per-photo voting would hand the decision to whichever single
        frame happened to be most confident.

        A photo the gate turns away is skipped, not fatal: registrants upload
        several photos precisely because some are bad. Only when *nothing*
        survives does the gate's own typed rejection propagate, so the app can
        show the same targeted retake tip a scan would.
        """
        self._plan()  # threads only: this route runs one model
        timer = StageTimer()
        totals: dict[int, float] = defaultdict(float)
        used = 0
        rejected = 0
        first_rejection: PipelineError | None = None

        with timer("breed"):
            for data in images:
                try:
                    image = decode_image(data)
                    detections = self._detector.detect(image)
                    crop, _quality, _primary = gate(image, detections, self._settings)
                    raw = self._breed.raw_probs(crop)
                except (InvalidImage, NoDogDetected, LowQuality) as exc:
                    # A photo this pipeline can honestly say something about is
                    # the requirement; the rest are dropped with a reason kept.
                    rejected += 1
                    first_rejection = first_rejection or exc
                    continue
                for index, prob in raw.items():
                    totals[index] += prob
                used += 1

        if used == 0:
            raise first_rejection or NoDogDetected(
                "We couldn't find a dog in these photos — try one where the dog fills the frame."
            )

        mean = {index: total / used for index, total in totals.items()}
        breed = estimate_breed(mean, self._settings, self._breed.model_id)

        log_request_summary(
            route="/v1/breed",
            elapsedMs=timer.elapsed_ms,
            stages=timer.stages,
            photosUsed=used,
            photosRejected=rejected,
            top=breed.top[0].label if breed.top else None,
            indieOrMix=breed.indie_or_mix,
            pipelineVersion=self._settings.pipeline_version,
        )
        return BreedResponse(
            breed=breed,
            photosUsed=used,
            photosRejected=rejected,
            pipelineVersion=self._settings.pipeline_version,
        )

    def dog_registrant(self, dog_id: str) -> str | None:
        return self._store.get_dog_registrant(dog_id)

    def index_photo(self, dog_id: str, photo_id: str) -> IndexResponse:
        """Index the photo stored at this dog+photo's canonical Storage path.

        Takes no path argument by design (BUG-009). The path is derived, so
        there is no parameter through which a caller — at *any* layer, not just
        the HTTP route — can point this at an object it doesn't own.
        """
        return self._index_image(
            dog_id, photo_id, self._store.fetch_image(canonical_storage_path(dog_id, photo_id))
        )

    def index_photo_bytes(self, dog_id: str, photo_id: str, data: bytes) -> IndexResponse:
        """Index already-fetched bytes — the backfill path for legacy photos
        stored as inline base64 rather than in Cloud Storage (BUG-011).

        Not on the ``Pipeline`` protocol: no route reaches it, and it must stay
        that way. It exists so an ops script can re-embed data that predates the
        Storage migration, from bytes it read itself.
        """
        return self._index_image(dog_id, photo_id, data)

    def _index_image(self, dog_id: str, photo_id: str, data: bytes) -> IndexResponse:
        # Defence in depth behind the route's ownership check: an embedding must
        # never be written for a dog that does not exist. `set(merge=True)` on
        # the Admin SDK *creates* documents, so without this the index path is a
        # way to conjure `dogs/{anything}` around firestore.rules entirely.
        if self._store.get_dog_registrant(dog_id) is None:
            raise NotFound("No such dog.")

        image = decode_image(data, formats=None)  # stored by the service, any era
        detections = self._detector.detect(image)
        crop, quality, _primary = gate(image, detections, self._settings)  # may raise typed 422

        self._plan()
        vector = self._embedder.embed(crop)
        # Firestore write is canonical (ADR-0007): persist before touching the index.
        self._store.write_photo_embedding(
            dog_id,
            photo_id,
            embedding=vector.tolist(),
            embedding_model_id=self._embedder.model_id,
            quality=quality,
        )
        # The dog's ranking meta, read once here so a new dog ranks by its area and
        # breed before the next rebuild; an archived dog stays out of the index.
        meta = self._store.get_dog_meta([dog_id]).get(dog_id, DogMeta())
        self.apply_dog_changes([DogChange(dog_id, meta)])
        self.apply_photo_changes([PhotoChange(photo_id, dog_id, vector.tolist())])

        breed_written = False
        if not self._store.has_other_indexed_photo(dog_id, photo_id):
            breed_block = self._safe_breed(crop, None)
            if breed_block is not None:
                self._store.write_dog_breed_estimate(dog_id, breed_block.model_dump(by_alias=True))
                breed_written = True
        return IndexResponse(indexed=True, quality=quality, breedWritten=breed_written)

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse:
        # Missing vectors still return removed=True — the index converges on rebuild.
        with self._lock:
            self._also_after_rebuild(lambda: self.delete_photo(dog_id, photo_id))
            held = self._vectors.get(photo_id)
            filed = self._index.dog_of(photo_id)
            if filed not in (None, dog_id) or (held is not None and held[0] != dog_id):
                # The route checked the caller owns dog_id, not this photo: a
                # photo of another dog stays in search (H15).
                return DeleteResponse(removed=False)
            self._vectors.pop(photo_id, None)
            self._index.remove(photo_id)
        return DeleteResponse(removed=True)

    def remove_dog(self, dog_id: str) -> DeleteResponse:
        """Take a whole dog out of search now, on archive or delete (ADR-0029).

        Marked inactive until the next rebuild, which then reads the truth from
        Firestore: still archived or gone stays out, restored comes back.
        """
        with self._lock:
            self._also_after_rebuild(lambda: self.remove_dog(dog_id))
            self._index.remove_dog(dog_id)
            meta = self._dog_meta.get(dog_id, DogMeta())
            meta.active = False
            self._dog_meta[dog_id] = meta
        return DeleteResponse(removed=True)

    # -- helpers --------------------------------------------------------------

    def _client_gate(
        self,
        image: Image,
        client: ClientDetection,
        timer: StageTimer,
        on_crop: Callable[[Image], None] | None = None,
    ) -> tuple[_ClientGate | None, str]:
        """Gate the phone's box; (None, why) whenever the server should look itself.
        ``on_crop`` sees the crop once it passes the geometry gate, before breed."""
        try:
            crop, quality, primary = gate_client_box(image, client, self._settings)
        except LowQuality as rejection:
            return None, f"gate:{rejection.reason}"
        if on_crop is not None:
            on_crop(crop)
        try:
            with timer("breed"):
                raw, dog_mass = probs_with_dog_mass(self._breed, crop)
        except Exception:  # an unverifiable box is simply not used
            logger.exception("breed stage failed on a client box; running the detector")
            return None, "breed_error"
        if dog_mass is None:
            return None, "no_dog_mass"
        if dog_mass < self._settings.client_box_min_dog_mass:
            return None, "low_dog_mass"
        return _ClientGate(crop, quality, primary, raw), "accepted"

    # -- CPU (ADR-0034) ----------------------------------------------------------

    def _plan(self) -> ScanPlan:
        """This request's CPU settings, applied to the calling thread."""
        plan = self._cpu.plan()
        self._cpu.threads_here(plan.threads)
        return plan

    def _on_side(self, plan: ScanPlan, fn: Callable[[], T]) -> Future[T]:
        if self._side is None:
            self._side = ThreadPoolExecutor(1, thread_name_prefix="scan-side")

        def run() -> T:
            self._cpu.threads_here(plan.threads)
            return fn()

        return self._side.submit(run)

    def _embed_timed(self, crop: Image, timer: StageTimer) -> np.ndarray:
        with timer("embed"):
            return self._embedder.embed(crop)

    def _breed_from_raw(self, raw: dict[int, float]) -> Breed | None:
        try:
            return estimate_breed(raw, self._settings, self._breed.model_id)
        except Exception:  # breed is never load-bearing for identity
            logger.exception("breed stage failed; continuing without a breed estimate")
            return None

    def _safe_breed(self, crop: object, timer: StageTimer | None) -> Breed | None:
        """Run the breed stage; on any failure log ERROR and return None."""
        try:
            if timer is not None:
                with timer("breed"):
                    raw = self._breed.raw_probs(crop)  # type: ignore[arg-type]
            else:
                raw = self._breed.raw_probs(crop)  # type: ignore[arg-type]
            return estimate_breed(raw, self._settings, self._breed.model_id)
        except Exception:  # breed is never load-bearing for identity
            logger.exception("breed stage failed; continuing without a breed estimate")
            return None


def _best_cosine(query: np.ndarray, photos: list[list[float]] | None) -> float | None:
    """The best raw cosine over a dog's photos, or None when it has none in search.
    The vectors are L2-normalised, as in the index."""
    import numpy as np

    if not photos:
        return None
    return float(np.max(np.asarray(photos, dtype=np.float32) @ query))


def _scan_breed(breed_block: Breed | None) -> list[BreedGuess]:
    if breed_block is None:
        return []
    return [BreedGuess(label=g.label, confidence=g.confidence) for g in breed_block.top]
