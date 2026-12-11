"""Review held and reported dog photos (ADR-0052). Vortex's tool, on berry:

    docker exec -it snoutbook-ai python -m app.admin.supa.photo_review <command>

  list                 held photos: why, score, open reports, how long
  show <photo>         a link to look at it (10 minutes)
  approve <photo>      release it: shown again, hero and map thumbnail restored
  remove <photo>       take it down for good: row, objects, vector; reports handled
  hold <photo>         hold it yourself (hidden at once)
  trust|untrust <uid>  a trusted reviewer's one report holds a photo
  scan [--apply]       run the filter over every photo, hero and map thumbnail;
                       with --apply hold what it flags (never deletes)
  sweep                move held photos' bytes to the private bucket (upkeep runs it)
  pending              how many holds Vortex hasn't been told about; marks them told
                       (the upkeep unit pings him with it)

Never deletes without ``remove``; ``scan`` only holds.
"""

from __future__ import annotations

import logging
import sys
from collections.abc import Callable
from typing import Any

from app.admin.supa.db import Db
from app.admin.supa.storage import AVATAR_BUCKET, BUCKET, HELD_BUCKET, Storage
from app.errors import NotFound
from app.pipeline.nsfw import NsfwClassifier, verdict

logger = logging.getLogger(__name__)
SHOW_SECONDS = 600


def list_holds(db: Db) -> list[tuple[Any, ...]]:
    return db.all(
        "select h.photo_id, h.dog_id, d.name, h.reason, h.score, h.created_at,"
        " (select count(*) from reports r where r.photo_id = h.photo_id and r.handled_at is null),"
        " h.moved_at is not null, d.primary_photo_id = h.photo_id"
        " from photo_holds h join dogs d on d.id = h.dog_id order by h.created_at"
    )


def _photo(db: Db, photo_id: str) -> tuple[str, str]:
    row = db.all("select dog_id, storage_path from dog_photos where id = %s", (photo_id,))
    if not row:
        raise NotFound(f"no photo {photo_id}")
    return row[0][0], row[0][1]


def sweep(db: Db, storage: Storage) -> int:
    """Bytes of photos held after upload (reports, a reviewer) leave the public bucket."""
    rows = db.all(
        "select h.photo_id, p.storage_path from photo_holds h"
        " join dog_photos p on p.id = h.photo_id"
        " where h.moved_at is null order by h.created_at limit 200"
    )
    for photo_id, name in rows:
        try:
            storage.move(name, src=BUCKET, dst=HELD_BUCKET)
        except NotFound:
            logger.warning("hold %s: no public object to move", photo_id)
        db.one(
            "update photo_holds set moved_at = now() where photo_id = %s returning 1", (photo_id,)
        )
    return len(rows)


# Reported avatars keep their bytes for the reviewer, under this prefix in the held bucket.
HELD_AVATARS = "avatars/"


def sweep_gone(db: Db, storage: Storage) -> tuple[int, int]:
    """Bytes nobody may see any more leave the public buckets (security review 12-11):
    photos of deleted dogs (the purge keeps them while a report holds the dog), and
    avatars that reports took down (profiles.avatar_path cleared, object still public)."""
    photos = db.all(
        "select o.name from storage.objects o join dogs d on d.id = split_part(o.name, '/', 1)"
        " where o.bucket_id = %s and d.status = 'deleted' order by o.created_at limit 200",
        (BUCKET,),
    )
    for (name,) in photos:
        try:
            storage.move(name, src=BUCKET, dst=HELD_BUCKET)
        except NotFound:
            logger.warning("deleted dog: no public object %s to move", name)
    avatars = db.all(
        "select o.name from storage.objects o where o.bucket_id = %s"
        " and not exists (select 1 from profiles p where p.avatar_path = o.name)"
        " and exists (select 1 from reports r where r.target_type = 'avatar'"
        " and r.body_snapshot = o.name and r.handled_at is null)"
        " order by o.created_at limit 200",
        (AVATAR_BUCKET,),
    )
    for (name,) in avatars:
        try:
            data = storage.download(name, bucket=AVATAR_BUCKET)
            storage.upload(HELD_AVATARS + name, data, bucket=HELD_BUCKET)
        except NotFound:
            logger.warning("held avatar: no public object %s to move", name)
        storage.remove([name], bucket=AVATAR_BUCKET)
    return len(photos), len(avatars)


def approve(db: Db, storage: Storage, photo_id: str) -> bool:
    _, name = _photo(db, photo_id)
    moved = db.one("select moved_at is not null from photo_holds where photo_id = %s", (photo_id,))
    if moved is None:
        return False
    if moved:
        storage.move(name, src=HELD_BUCKET, dst=BUCKET)
    return bool(db.one("select public.release_photo(%s)", (photo_id,)))


def remove(db: Db, storage: Storage, photo_id: str) -> None:
    """For good. The key photo of a dog is replaced by its oldest other gallery
    photo (the owner can pick another); the hero stays empty until they do."""
    dog_id, name = _photo(db, photo_id)

    def work(cur: Any) -> None:  # noqa: ANN401 — psycopg cursor
        cur.execute("select primary_photo_id from dogs where id = %s for update", (dog_id,))
        primary = cur.fetchone()
        cur.execute(
            "update reports set handled_at = now() where photo_id = %s and handled_at is null",
            (photo_id,),
        )
        cur.execute("delete from held_heroes where photo_id = %s", (photo_id,))
        cur.execute("delete from dog_photos where id = %s", (photo_id,))
        if primary and primary[0] == photo_id:
            cur.execute(
                "update dogs set photo_base64 = null, primary_photo_id = (select id from dog_photos"
                " where dog_id = %s and type in ('body', 'face') and not exists (select 1 from"
                " photo_holds h where h.photo_id = dog_photos.id) order by created_at limit 1)"
                " where id = %s",
                (dog_id, dog_id),
            )
            cur.execute("update map_pins set thumb = null where dog_id = %s", (dog_id,))

    db.run(work)  # the row's delete is logged: every box drops the vector
    for bucket in (BUCKET, HELD_BUCKET):
        storage.remove([name], bucket=bucket)


def hold(db: Db, storage: Storage, photo_id: str) -> bool:
    made = bool(db.one("select public.hold_photo(%s, 'admin')", (photo_id,)))
    sweep(db, storage)
    return made


def pending(db: Db) -> int:
    return len(
        db.all("update photo_holds set notified_at = now() where notified_at is null returning 1")
    )


def signed_url(storage: Storage, name: str, bucket: str) -> str:
    return storage.sign(name, bucket=bucket, seconds=SHOW_SECONDS)


def scan(
    db: Db,
    storage: Storage,
    nsfw: NsfwClassifier,
    *,
    hold_at: float,
    reject_at: float,
    apply: bool,
    out: Callable[[str], None] = print,
) -> dict[str, int]:
    """The backfill: score every attached photo and every hero and thumbnail. A
    flagged photo (held or refused band) is held; a flagged hero or thumbnail holds
    its dog's key photo, which hides both. Nothing is deleted."""
    import base64
    from io import BytesIO

    from PIL import Image

    counts = {"photos": 0, "heroes": 0, "thumbs": 0, "flagged": 0, "held": 0, "unreadable": 0}
    flagged: set[str] = set()

    def score(raw: bytes) -> float | None:
        try:
            image = Image.open(BytesIO(raw))
            image.load()
        except Exception:  # noqa: BLE001 — reported, never fatal
            counts["unreadable"] += 1
            return None
        return nsfw.scores([image])[0]

    def note(kind: str, ident: str, dog: str, p: float | None, photo: str | None) -> None:
        v = "unreadable" if p is None else verdict(p, hold_at, reject_at)
        out(f"{kind:5} {ident:40} dog {dog:24} {'-' if p is None else f'{p:.3f}':>6} {v}")
        if v in ("held", "rejected") and photo:
            counts["flagged"] += 1
            flagged.add(photo)

    for dog_id, photo_id, name in db.all(
        "select dog_id, id, storage_path from dog_photos order by dog_id, id"
    ):
        try:
            raw = storage.download(name)
        except NotFound:
            try:
                raw = storage.download(name, bucket=HELD_BUCKET)
            except NotFound:
                out(f"photo {photo_id:40} dog {dog_id:24}      - missing object")
                continue
        counts["photos"] += 1
        note("photo", photo_id, dog_id, score(raw), photo_id)
    for dog_id, primary, hero, thumb in db.all(
        "select d.id, d.primary_photo_id, d.photo_base64, p.thumb from dogs d"
        " left join map_pins p on p.dog_id = d.id where d.status <> 'deleted' order by d.id"
    ):
        for kind, text in (("hero", hero), ("thumb", thumb)):
            if not text:
                continue
            counts["heroes" if kind == "hero" else "thumbs"] += 1
            try:
                raw = base64.b64decode(text)
            except ValueError:
                raw = b""
            note(kind, dog_id, dog_id, score(raw), primary)
    if apply:
        for photo_id in sorted(flagged):
            if db.one("select public.hold_photo(%s, 'filter')", (photo_id,)):
                counts["held"] += 1
        sweep(db, storage)
    return counts


def main(argv: list[str]) -> int:
    from app.admin.supa import shared
    from app.config import get_settings

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    s = get_settings()
    cmd, args = (argv[0], argv[1:]) if argv else ("", [])
    one_arg = {"show", "approve", "remove", "hold", "trust", "untrust"}
    if cmd not in one_arg | {"list", "scan", "sweep", "pending"} or (
        cmd in one_arg and len(args) != 1
    ):
        print(__doc__)
        return 2
    db, storage = shared(s)
    if cmd == "list":
        rows = list_holds(db)
        for pid, dog, name, reason, score, at, reports, moved, key in rows:
            sc = "-" if score is None else f"{score:.2f}"
            print(
                f"{pid}  dog {dog} ({name}){' KEY' if key else ''}  {reason} {sc}  "
                f"reports {reports}  since {at:%Y-%m-%d %H:%M}"
                + ("" if moved else "  (bytes still public)")
            )
        print(f"{len(rows)} held")
    elif cmd == "show":
        dog_id, name = _photo(db, args[0])
        # Held for review, or its dog deleted (sweep_gone moved the bytes there).
        held = db.one(
            "select 1 where exists (select 1 from photo_holds where photo_id = %s)"
            " or exists (select 1 from dogs where id = %s and status = 'deleted')",
            (args[0], dog_id),
        )
        print(signed_url(storage, name, HELD_BUCKET if held else BUCKET))
    elif cmd == "approve":
        print("released" if approve(db, storage, args[0]) else "was not held")
    elif cmd == "remove":
        remove(db, storage, args[0])
        print("removed")
    elif cmd == "hold":
        print("held" if hold(db, storage, args[0]) else "already held, or no such photo")
    elif cmd == "trust":
        db.one(
            "insert into trusted_reviewers (uid) values (%s::uuid) on conflict do nothing",
            (args[0],),
        )
        print("trusted")
    elif cmd == "untrust":
        db.one("delete from trusted_reviewers where uid = %s::uuid", (args[0],))
        print("untrusted")
    elif cmd == "sweep":
        print(f"moved {sweep(db, storage)}")
    elif cmd == "pending":
        print(pending(db))
    elif cmd == "scan":
        from app.pipeline.nsfw import build_nsfw

        nsfw = build_nsfw(s.active_nsfw)
        if nsfw is None:
            print("ACTIVE_NSFW is not set")
            return 2
        counts = scan(
            db,
            storage,
            nsfw,
            hold_at=s.nsfw_hold_at,
            reject_at=s.nsfw_reject_at,
            apply="--apply" in args,
        )
        print(" ".join(f"{k}={v}" for k, v in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
