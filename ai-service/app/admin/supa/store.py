"""The AdminStore on Supabase (ADR-0049): Postgres for documents, Storage for
photos. Same contract as ``FirebaseAdminStore``; the schema it reads is
``supabase/migrations``. ``watch_index`` follows ``change_log`` (filled by
triggers on dogs, dog_photos, scan_confirmations and map_pins) in place of the
Firestore listeners (ADR-0032)."""

from __future__ import annotations

import datetime as dt
import logging
import threading
import time
from collections.abc import Callable, Iterable
from typing import Any

from app.admin.firebase import dog_meta_from_doc
from app.admin.supa.db import Db
from app.admin.supa.storage import HELD_BUCKET, Storage, object_name
from app.api.schemas import Quality
from app.errors import NotFound
from app.pipeline.confirmations import ConfirmationRecord, learned_stamp, may_learn
from app.pipeline.ranking import DogMeta
from app.search.sync import DogChange, PhotoChange, SyncStats

logger = logging.getLogger(__name__)

DOG_COLUMNS = (
    "id, status, archived_at, approx_geohash, breed_label, breed_estimate, kind,"
    " registered_by::text"
)
CONF_COLUMNS = "scan_id, dog_id, created_at, reviewed_at, learned, pick is not null, training_ok"


NOT_HELD = " and not exists (select 1 from photo_holds h where h.photo_id = dog_photos.id)"


def not_held(db: Db) -> str:
    """The held-photo filter; empty on a database without photo_holds yet (the
    service may go live before part 1 of the photo-safety migration)."""
    if getattr(db, "has_photo_holds", False):  # once there, it stays: ask no more
        return NOT_HELD
    if not db.one("select to_regclass('public.photo_holds') is not null"):
        return ""
    db.has_photo_holds = True  # type: ignore[attr-defined]
    return NOT_HELD


def dog_meta_from_row(row: tuple[Any, ...]) -> DogMeta:
    """``DOG_COLUMNS`` minus the id, through the one Firestore-shaped reader."""
    status, archived_at, geohash, breed_label, estimate, kind, registrant = row
    return dog_meta_from_doc(
        {
            "status": status,
            "archivedAt": archived_at,
            "approxLocation": {"geohash": geohash},
            "breedLabel": breed_label,
            "breedEstimate": estimate,
            "kind": kind,
            "registeredBy": registrant,
        }
    )


def confirmation_doc(row: tuple[Any, ...]) -> dict[str, Any]:
    """``CONF_COLUMNS`` minus the id as the Firestore-shaped dict ``may_learn`` reads."""
    dog_id, created_at, reviewed_at, learned, has_pick, training_ok = row
    doc: dict[str, Any] = {
        "dogId": dog_id,
        "createdAt": created_at,
        "reviewedAt": reviewed_at,
        "learned": learned,
        "trainingOk": training_ok,
    }
    if has_pick:
        doc["pick"] = True
    return {k: v for k, v in doc.items() if v is not None}


def confirmation_record(
    conf_id: str, doc: dict[str, Any], crop: bytes | None = None
) -> ConfirmationRecord | None:
    dog_id = doc.get("dogId")
    if not isinstance(dog_id, str) or not dog_id or not may_learn(doc):
        return None
    created = doc.get("createdAt")
    learned = doc.get("learned")
    return ConfirmationRecord(
        conf_id=conf_id,
        dog_id=dog_id,
        created_at=created.timestamp() if isinstance(created, dt.datetime) else 0.0,
        learned=learned if isinstance(learned, dict) else None,
        crop=crop,
    )


class SupabaseAdminStore:
    def __init__(
        self,
        db: Db,
        storage: Storage,
        *,
        watch_db: Callable[[], Db] | None = None,
        poll_seconds: float = 5.0,
    ) -> None:
        self._db = db
        self._storage = storage
        # The poller gets its own connection so a scan never waits behind it.
        self._watch_db = watch_db or (lambda: db)
        self._poll_seconds = poll_seconds

    @classmethod
    def from_settings(cls, settings: Any) -> SupabaseAdminStore:  # noqa: ANN401 — Settings
        from app.admin.supa import shared

        db, storage = shared(settings)
        return cls(
            db,
            storage,
            watch_db=lambda: Db.from_file(settings.supabase_db_url_file),
            poll_seconds=settings.supabase_poll_seconds,
        )

    # -- photos -----------------------------------------------------------------
    # A held photo (ADR-0052, photo_holds) is never in the index: every read of
    # vectors below filters it out, and a hold or release is logged as the photo's
    # change, so the watcher drops or adds it like any other.

    def fetch_image(self, storage_path: str) -> bytes:
        name = object_name(storage_path)
        if name is None:
            raise NotFound(f"No image at {storage_path}")
        dog_id, photo = name.split("/")
        # Only a photo attached to a registered dog: an upload whose dog was
        # never registered is a draft (ADR-0045) and never indexed.
        if not self._db.one(
            "select 1 from dog_photos where dog_id = %s and id = %s", (dog_id, photo[:-4])
        ):
            raise NotFound(f"No photo at {storage_path}")
        try:
            return self._storage.download(name)
        except NotFound:
            # Held at upload: its vector is written but stays out of the index.
            return self._storage.download(name, bucket=HELD_BUCKET)

    def write_photo_embedding(
        self,
        dog_id: str,
        photo_id: str,
        *,
        embedding: list[float],
        embedding_model_id: str,
        quality: Quality,
    ) -> None:
        from psycopg.types.json import Jsonb

        self._db.one(
            "update dog_photos set embedding = %s::real[], embedding_model_id = %s, quality = %s,"
            " updated_at = now() where dog_id = %s and id = %s returning 1",
            (
                [float(x) for x in embedding],
                embedding_model_id,
                Jsonb(quality.model_dump(by_alias=True)),
                dog_id,
                photo_id,
            ),
        )

    def get_dog_registrant(self, dog_id: str) -> str | None:
        uid = self._db.one(
            "select registered_by::text from dogs where id = %s and status <> 'deleted'", (dog_id,)
        )
        return uid if isinstance(uid, str) and uid else None

    def has_other_indexed_photo(self, dog_id: str, photo_id: str) -> bool:
        return bool(
            self._db.one(
                "select exists (select 1 from dog_photos where dog_id = %s and id <> %s"
                " and embedding is not null)",
                (dog_id, photo_id),
            )
        )

    def write_dog_breed_estimate(self, dog_id: str, breed_estimate: dict[str, Any]) -> None:
        from psycopg.types.json import Jsonb

        self._db.one(
            "update dogs set breed_estimate = %s, updated_at = now() where id = %s returning 1",
            (Jsonb(breed_estimate), dog_id),
        )

    def iter_active_embeddings(
        self, embedding_model_id: str
    ) -> Iterable[tuple[str, str, list[float]]]:
        # Binary: exact whatever extra_float_digits says, and 3 KB a photo, not 8.
        # Every reload sends them all, out of the free plan's 5 GB a month.
        rows = self._db.all(
            "select id, dog_id, embedding from dog_photos where embedding_model_id = %s"
            " and embedding is not null" + not_held(self._db),
            (embedding_model_id,),
            binary=True,
        )
        for photo_id, dog_id, vector in rows:
            if vector:
                yield photo_id, dog_id, list(vector)

    def iter_indexable_photos(self) -> Iterable[tuple[str, str, bytes | None]]:
        rows = self._db.all(
            "select dog_id, id, storage_path from dog_photos where type in ('body', 'face')"
            + not_held(self._db)
            + " order by dog_id, id"
        )
        for dog_id, photo_id, path in rows:
            try:
                payload: bytes | None = self._storage.download(path)
            except NotFound:
                payload = None
            yield dog_id, photo_id, payload

    # -- dogs ---------------------------------------------------------------------

    def get_dog_meta(self, dog_ids: list[str]) -> dict[str, DogMeta]:
        if not dog_ids:
            return {}
        rows = self._db.all(f"select {DOG_COLUMNS} from dogs where id = any(%s)", (list(dog_ids),))
        return {row[0]: dog_meta_from_row(row[1:]) for row in rows}

    def iter_dog_meta(self) -> Iterable[tuple[str, DogMeta]]:
        for row in self._db.all(f"select {DOG_COLUMNS} from dogs"):
            yield row[0], dog_meta_from_row(row[1:])

    def iter_pinned_pets(self) -> Iterable[str]:
        return [r[0] for r in self._db.all("select dog_id from map_pins where kind = 'pet'")]

    # -- scan confirmations (ADR-0036) --------------------------------------------

    def write_scan_receipt(
        self, scan_id: str, receipt: dict[str, Any], *, timeout: float, ttl_hours: int
    ) -> None:
        from psycopg.types.json import Jsonb

        def work(cur: Any) -> None:  # noqa: ANN401
            cur.execute(
                "select set_config('statement_timeout', %s, true)", (f"{int(timeout * 1000)}ms",)
            )
            cur.execute(
                "select public.write_scan_receipt(%s, %s, %s)", (scan_id, Jsonb(receipt), ttl_hours)
            )

        self._db.run(work)

    def iter_learned_confirmations(self) -> Iterable[ConfirmationRecord]:
        rows = self._db.all(
            f"select {CONF_COLUMNS} from scan_confirmations"
            " where status = 'approved' and answer = 'yes'"
        )
        for row in rows:
            record = confirmation_record(row[0], confirmation_doc(row[1:]))
            if record is not None:
                yield record

    def confirmation_crop(self, conf_id: str) -> bytes | None:
        crop = self._db.one("select crop from scan_confirmations where scan_id = %s", (conf_id,))
        return bytes(crop) if crop is not None else None

    def receipt_crop_sha(self, conf_id: str) -> str | None:
        sha = self._db.one(
            "select crop_sha256 from scan_receipts where scan_id = %s and expire_at > now()",
            (conf_id,),
        )
        return sha if isinstance(sha, str) else None

    def write_confirmation_learned(
        self, conf_id: str, learned: dict[str, Any]
    ) -> dict[str, Any] | None:
        """First writer wins per modelId, under a row lock (the Firestore transaction)."""
        from psycopg.types.json import Jsonb

        def work(cur: Any) -> dict[str, Any] | None:  # noqa: ANN401
            cur.execute(
                f"select status, answer, extract(epoch from now())::float8, {CONF_COLUMNS}"
                " from scan_confirmations where scan_id = %s for update",
                (conf_id,),
            )
            row = cur.fetchone()
            if row is None or row[0] != "approved" or row[1] != "yes":
                return None
            now, doc = row[2], confirmation_doc(row[4:])
            if not may_learn(doc):
                return None
            current = doc.get("learned")
            if isinstance(current, dict) and current.get("modelId") == learned.get("modelId"):
                return current
            value = {**learned, **learned_stamp(doc, learned, now)}
            cur.execute(
                "update scan_confirmations set learned = %s where scan_id = %s",
                (Jsonb(value), conf_id),
            )
            return learned

        return self._db.run(work)

    # -- the change feed (ADR-0032 on Postgres) -----------------------------------

    def watch_index(
        self,
        embedding_model_id: str,
        *,
        on_photos: Callable[[list[PhotoChange]], None],
        on_dogs: Callable[[list[DogChange]], None],
        stats: SyncStats | None = None,
        on_confirmations: Callable[[list[ConfirmationRecord]], None] | None = None,
        on_pinned_pets: Callable[[set[str]], None] | None = None,
    ) -> ChangeLogWatch:
        watch = ChangeLogWatch(
            self._watch_db(),
            embedding_model_id,
            on_photos=on_photos,
            on_dogs=on_dogs,
            stats=stats,
            on_confirmations=on_confirmations,
            on_pinned_pets=on_pinned_pets,
            poll_seconds=self._poll_seconds,
        )
        watch.start()
        return watch


# A change committed by a transaction that took longer than this to commit can
# be missed; the TTL rebuild is the safety net, as it was for Firestore.
WINDOW_SECONDS = 60
# Polls failing this long: give up, the pipeline reopens with a full read.
GIVE_UP_SECONDS = 3600
# Changes that can't be applied this often in a row are left to the next full read.
APPLY_TRIES = 5


class ChangeLogWatch:
    """A poller thread over ``change_log`` with the Firestore watch's handle.

    The first pass delivers everything (a full read, like a first snapshot);
    after that each pass reads change_log rows past the cursor, plus the last
    minute again, since identity values are handed out before commit and a
    row can become visible after a later one. A row is applied once: the seqs
    already seen inside that window are remembered. Each change re-reads the
    row as it is now, so applying one twice is harmless anyway."""

    def __init__(
        self,
        db: Db,
        model_id: str,
        *,
        on_photos: Callable[[list[PhotoChange]], None],
        on_dogs: Callable[[list[DogChange]], None],
        stats: SyncStats | None,
        on_confirmations: Callable[[list[ConfirmationRecord]], None] | None,
        on_pinned_pets: Callable[[set[str]], None] | None,
        poll_seconds: float,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._db, self._model = db, model_id
        self._on_photos, self._on_dogs, self._stats = on_photos, on_dogs, stats
        self._on_confirmations, self._on_pins = on_confirmations, on_pinned_pets
        self._poll, self._clock = poll_seconds, clock
        self._stop = threading.Event()
        self._dead = False
        self._cursor = 0
        self._seen: set[int] = set()
        self._tries = 0
        self._thread = threading.Thread(target=self._run, name="change-log-watch", daemon=True)

    def start(self) -> None:
        self._initial()  # in the caller: a failure here is a failure to open
        self._thread.start()

    def alive(self) -> bool:
        return not self._dead and self._thread.is_alive()

    def close(self) -> None:
        self._stop.set()

    # -- passes ---------------------------------------------------------------

    def _initial(self) -> None:
        def work(cur: Any) -> tuple[Any, ...]:  # noqa: ANN401
            cur.execute("set transaction isolation level repeatable read")
            cur.execute(
                "select coalesce(max(seq), 0), coalesce(array_agg(seq) filter"
                " (where at > now() - make_interval(secs => %s)), '{}') from change_log",
                (WINDOW_SECONDS,),
            )
            cursor, recent = cur.fetchone()
            cur.execute(f"select {DOG_COLUMNS} from dogs")
            dogs = cur.fetchall()
            cur.execute("select to_regclass('public.photo_holds') is not null")
            held = NOT_HELD if cur.fetchone()[0] else ""
            cur.execute(
                "select id, dog_id, embedding from dog_photos"
                " where embedding_model_id = %s and embedding is not null" + held,
                (self._model,),
                binary=True,  # as iter_active_embeddings
            )
            photos = cur.fetchall()
            confs: list[Any] = []
            if self._on_confirmations is not None:
                cur.execute(
                    f"select {CONF_COLUMNS} from scan_confirmations"
                    " where status = 'approved' and answer = 'yes'"
                )
                confs = cur.fetchall()
            pins: list[Any] = []
            if self._on_pins is not None:
                cur.execute("select dog_id from map_pins where kind = 'pet'")
                pins = cur.fetchall()
            return cursor, set(recent), dogs, photos, confs, pins

        cursor, recent, dogs, photos, confs, pins = self._db.run(work)
        # The window's changes are in this read already: not applied again.
        self._cursor, self._seen = cursor, recent
        if self._stats is not None:
            self._stats.record_initial_snapshot()
            self._stats.record_snapshot(len(dogs) + len(photos) + len(confs) + len(pins))
        logger.info(
            "index listener first snapshot",
            extra={"listener": "change_log", "docs": len(dogs) + len(photos)},
        )
        # Dogs first: a photo is only indexed under a dog known to be active.
        self._on_dogs([DogChange(r[0], dog_meta_from_row(r[1:])) for r in dogs])
        self._on_photos([PhotoChange(p, d, list(v)) for p, d, v in photos if v])
        if self._on_confirmations is not None:
            records = [confirmation_record(r[0], confirmation_doc(r[1:])) for r in confs]
            self._on_confirmations([r for r in records if r is not None])
        if self._on_pins is not None:
            self._on_pins({r[0] for r in pins})

    def _run(self) -> None:
        last_ok = self._clock()
        while not self._stop.wait(self._poll):
            try:
                self.poll_once()
                last_ok = self._clock()
            except Exception:  # noqa: BLE001 — keep polling, the index stays as it was
                logger.warning("change_log poll failed", exc_info=True)
                if self._clock() - last_ok > GIVE_UP_SECONDS:
                    self._dead = True
                    return

    def poll_once(self) -> int:
        rows = self._db.all(
            "select seq, tbl, id, dog_id from change_log where seq > %s"
            " or at > now() - make_interval(secs => %s) order by seq limit 5000",
            (self._cursor, WINDOW_SECONDS),
        )
        fresh = [r for r in rows if r[0] not in self._seen]
        by_table: dict[str, dict[str, str | None]] = {}
        for _, tbl, id_, dog_id in fresh:
            by_table.setdefault(tbl, {})[id_] = dog_id
        if fresh:
            try:
                self._apply(by_table)
            except Exception:
                self._tries += 1
                if self._tries < APPLY_TRIES:
                    raise
                # Not the connection: don't let it hold up every later change.
                logger.exception("change_log: gave up on %d change(s)", len(fresh))
            self._tries = 0
        # Only now: a change whose read failed comes back with the next poll.
        self._seen = {r[0] for r in rows}
        if rows:
            self._cursor = max(self._cursor, max(r[0] for r in rows))
        if fresh and self._stats is not None:
            self._stats.record_snapshot(len(fresh))
        return len(fresh)

    def _apply(self, changed: dict[str, dict[str, str | None]]) -> None:
        if dogs := changed.get("dogs"):
            rows = {
                r[0]: r
                for r in self._db.all(
                    f"select {DOG_COLUMNS} from dogs where id = any(%s)", (list(dogs),)
                )
            }
            self._on_dogs(
                [DogChange(d, dog_meta_from_row(rows[d][1:]) if d in rows else None) for d in dogs]
            )
        if photos := changed.get("dog_photos"):
            rows = {
                r[0]: r
                for r in self._db.all(
                    "select id, dog_id, embedding::float8[] from dog_photos where id = any(%s)"
                    " and embedding_model_id = %s and embedding is not null" + not_held(self._db),
                    (list(photos), self._model),
                )
            }
            self._on_photos(
                [
                    PhotoChange(p, rows[p][1], list(rows[p][2]))
                    if p in rows
                    else PhotoChange(p, dog or "", None)
                    for p, dog in photos.items()
                ]
            )
        if (confs := changed.get("scan_confirmations")) and self._on_confirmations is not None:
            rows = {
                r[0]: r
                for r in self._db.all(
                    f"select {CONF_COLUMNS}, crop from scan_confirmations where scan_id = any(%s)"
                    " and status = 'approved' and answer = 'yes'",
                    (list(confs),),
                )
            }
            out = []
            for c, dog in confs.items():
                row = rows.get(c)
                record = None
                if row is not None:
                    crop = bytes(row[-1]) if row[-1] is not None else None
                    record = confirmation_record(c, confirmation_doc(row[1:-1]), crop)
                out.append(record or ConfirmationRecord(c, dog or "", 0.0, removed=True))
            self._on_confirmations(out)
        if changed.get("map_pins") and self._on_pins is not None:
            self._on_pins(
                {r[0] for r in self._db.all("select dog_id from map_pins where kind = 'pet'")}
            )
