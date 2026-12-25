"""BACKEND=supabase against a real Postgres with the schema applied
(supabase/migrations). Skipped unless SB_TEST_DSN names one: CI runs the SQL's
own pgTAP suite; this is the Python side's check that its SQL fits the schema."""

from __future__ import annotations

import os
import random
import time
import uuid
from collections.abc import Iterator
from typing import Any

import pytest

from app.admin.board import CAMERA_OFFER
from app.admin.push import Push
from app.admin.supa.board import SupabaseBoard
from app.admin.supa.claim import Claimer
from app.admin.supa.db import Db
from app.admin.supa.eraser import SupabaseDogEraser, SupabasePhotoEraser
from app.admin.supa.push import SupabaseNotifier, drain_queue
from app.admin.supa.storage import AVATAR_BUCKET, BUCKET, HELD_BUCKET
from app.admin.supa.store import SupabaseAdminStore
from app.api.schemas import Quality
from app.errors import Conflict, NotFound

Q = Quality(dogConfidence=0.9, bboxArea=0.5, sharpness=100.0)
DSN = os.environ.get("SB_TEST_DSN", "")
pytestmark = pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")


class FakeStorage:
    """Both buckets; ``removed`` lists what left the public one."""

    def __init__(self) -> None:
        self.objects: dict[str, bytes] = {}
        self.held: dict[str, bytes] = {}
        self.avatars: dict[str, bytes] = {}
        self.removed: list[str] = []
        self.removed_held: list[str] = []
        self.removed_avatars: list[str] = []

    def _b(self, bucket: str) -> dict[str, bytes]:
        return {BUCKET: self.objects, AVATAR_BUCKET: self.avatars}.get(bucket, self.held)

    def download(self, name: str, *, bucket: str = BUCKET) -> bytes:
        if name not in self._b(bucket):
            raise NotFound(name)
        return self._b(bucket)[name]

    def upload(self, name: str, data: bytes, *, bucket: str = BUCKET, max_age: int = 3600) -> None:
        self._b(bucket)[name] = data

    def list_names(self, prefix: str, *, bucket: str = BUCKET) -> list[str]:
        return [n for n in self._b(bucket) if n.startswith(prefix + "/")]

    def remove(self, names: list[str], *, bucket: str = BUCKET) -> None:
        {BUCKET: self.removed, AVATAR_BUCKET: self.removed_avatars}.get(
            bucket, self.removed_held
        ).extend(names)
        for n in names:
            self._b(bucket).pop(n, None)

    def remove_dog(self, dog_id: str) -> None:
        for bucket in (BUCKET, HELD_BUCKET):
            self.remove(self.list_names(dog_id, bucket=bucket), bucket=bucket)

    def move(self, name: str, *, src: str, dst: str) -> None:
        self.upload(name, self.download(name, bucket=src), bucket=dst)
        self.remove([name], bucket=src)


class RecordingSender:
    def __init__(self, dead: set[str] | None = None) -> None:
        self.sent: list[tuple[list[str], Push]] = []
        self.dead = dead or set()

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        self.sent.append((tokens, push))
        return [t for t in tokens if t in self.dead]


@pytest.fixture
def db() -> Iterator[Db]:
    d = Db(DSN)
    yield d
    d.close()


@pytest.fixture
def ids(db: Db) -> dict[str, str]:
    """Two users and a street dog with one photo, all with fresh ids."""
    tag = uuid.uuid4().hex[:8]
    out = {
        "owner": str(uuid.uuid4()),
        "other": str(uuid.uuid4()),
        "dog": f"d{tag}",
        "photo": f"p{tag}",
    }
    db.one("insert into auth.users (id) values (%s), (%s)", (out["owner"], out["other"]))
    db.one(
        "insert into profiles (id, display_name) values (%s, 'Asha'), (%s, 'Ravi')",
        (out["owner"], out["other"]),
    )
    db.one(
        "insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by)"
        " values (%s, 'Bruno', 'male', 'adult', 'no', 'street', 'tdr1v', %s)",
        (out["dog"], out["owner"]),
    )
    db.one(
        "insert into dog_photos (id, dog_id, type, storage_path) values (%s, %s, 'body', %s)",
        (out["photo"], out["dog"], f"{out['dog']}/{out['photo']}.jpg"),
    )
    return out


def _store(db: Db, storage: FakeStorage | None = None) -> SupabaseAdminStore:
    return SupabaseAdminStore(db, storage or FakeStorage(), watch_db=lambda: db)  # type: ignore[arg-type]


def test_store_round_trip(db: Db, ids: dict[str, str]) -> None:
    storage = FakeStorage()
    store = _store(db, storage)
    dog, photo = ids["dog"], ids["photo"]
    storage.objects[f"{dog}/{photo}.jpg"] = b"jpeg"
    assert store.fetch_image(f"dogs/{dog}/photos/{photo}.jpg") == b"jpeg"
    with pytest.raises(NotFound):  # uploaded, never attached: a draft
        store.fetch_image(f"dogs/{dog}/photos/nope.jpg")
    assert store.get_dog_registrant(dog) == ids["owner"]
    assert store.get_dog_registrant("missing") is None
    assert not store.has_other_indexed_photo(dog, "x")
    store.write_photo_embedding(
        dog, photo, embedding=[0.25] * 4, embedding_model_id="m-test", quality=Q
    )
    assert (photo, dog, [0.25] * 4) in list(store.iter_active_embeddings("m-test"))
    assert store.has_other_indexed_photo(dog, "x")
    store.write_dog_breed_estimate(dog, {"top": [{"label": "Indie", "confidence": 0.7}]})
    meta = store.get_dog_meta([dog, "missing"])
    assert list(meta) == [dog] and meta[dog].breed_top[0].label == "Indie"
    assert meta[dog].geohash == "tdr1v" and meta[dog].registrant == ids["owner"]
    assert dict(store.iter_dog_meta())[dog].active
    assert [(d, p, b) for d, p, b in store.iter_indexable_photos() if d == dog] == [
        (dog, photo, b"jpeg")
    ]


def test_receipt_and_learned_first_writer_wins(db: Db, ids: dict[str, str]) -> None:
    store = _store(db)
    scan = f"s{ids['dog']}"
    receipt = {
        "uid": ids["other"],
        "mode": "match",
        "rows": {ids["dog"]: 0},
        "area": None,
        "topDogId": ids["dog"],
        "topScore": 0.9,
        "modelId": "m",
        "breedTop3": [],
        "pipelineVersion": "v",
        "cropSha256": "ab" * 32,
    }
    store.write_scan_receipt(scan, receipt, timeout=2.0, ttl_hours=24)
    assert store.receipt_crop_sha(scan) == "ab" * 32
    db.one(
        "insert into scan_confirmations (scan_id, dog_id, confirmer_uid, answer, status,"
        " crop, scan,"
        " pick, training_ok) values (%s, %s, %s, 'yes', 'approved', '\\x00ff', '{}', '{}', true)",
        (scan, ids["dog"], ids["other"]),
    )
    assert store.confirmation_crop(scan) == b"\x00\xff"
    assert [r.conf_id for r in store.iter_learned_confirmations() if r.conf_id == scan] == [scan]
    first = store.write_confirmation_learned(scan, {"modelId": "m", "vector": [1.0]})
    again = store.write_confirmation_learned(scan, {"modelId": "m", "vector": [2.0]})
    assert first == {"modelId": "m", "vector": [1.0]}
    assert again is not None and again["vector"] == [1.0] and isinstance(again["addedAt"], float)


def test_change_log_watch(db: Db, ids: dict[str, str]) -> None:
    store = _store(db)
    got: dict[str, list[Any]] = {"photos": [], "dogs": [], "pins": []}
    store.write_photo_embedding(
        ids["dog"],
        ids["photo"],
        embedding=[1.0, 0.0],
        embedding_model_id="m-w",
        quality=Q,
    )
    watch = store.watch_index(
        "m-w",
        on_photos=got["photos"].extend,
        on_dogs=got["dogs"].extend,
        on_pinned_pets=got["pins"].append,
    )
    try:
        assert any(c.photo_id == ids["photo"] and c.vector == [1.0, 0.0] for c in got["photos"])
        assert any(c.dog_id == ids["dog"] for c in got["dogs"])
        got["photos"].clear()
        got["dogs"].clear()
        db.one("update dogs set archived_at = now() where id = %s", (ids["dog"],))
        db.one(
            "insert into map_pins (dog_id, cell, kind, name) values"
            " (%s, 'tdr1v9q7', 'street', 'B')",
            (ids["dog"],),
        )
        watch.poll_once()
        mine = [c for c in got["dogs"] if c.dog_id == ids["dog"]]  # other tests share the db
        assert len(mine) == 1 and mine[0].meta is not None and not mine[0].meta.active
        assert len(got["pins"]) == 2
        got["dogs"].clear()
        watch.poll_once()
        assert not [c for c in got["dogs"] if c.dog_id == ids["dog"]]  # each change once
        db.one("delete from dogs where id = %s", (ids["dog"],))
        watch.poll_once()
        assert [c.meta for c in got["dogs"] if c.dog_id == ids["dog"]] == [None]
        assert [c.vector for c in got["photos"] if c.photo_id == ids["photo"]] == [None]
    finally:
        watch.close()


def test_board_meet_and_add(db: Db, ids: dict[str, str]) -> None:
    board = SupabaseBoard(db)
    meet = board.record_meet(ids["other"], ids["dog"], ids["owner"], "scan-x")
    assert meet is not None and meet.dog_id == ids["dog"] and meet.first
    assert board.record_meet(ids["other"], ids["dog"], ids["owner"], "scan-y") is None
    assert board.record_add(ids["owner"], ids["dog"]) is not None
    board.offer(ids["other"], [ids["dog"]], "scan-z")
    offer = board.find_offer(ids["other"], ids["dog"])
    assert offer is not None and offer.scan_id == "scan-z"
    board.offer(ids["other"], [], "scan-w")  # a second scan keeps the first one's offer (M12)
    assert board.find_offer(ids["other"], ids["dog"], "scan-z") == offer
    board.close_offer(ids["other"], "scan-z")
    assert board.find_offer(ids["other"], ids["dog"], "scan-z") is None
    found = board.find_offer(ids["other"], ids["dog"], "scan-w")
    assert found is not None and found.scan_id == "scan-w"
    board.offer(ids["other"], [ids["dog"]])  # a camera offer: scan_key ''
    board.offer(ids["other"], [], "scan-v")  # a newer pick offer must not hide it
    camera = board.find_offer(ids["other"], ids["dog"], CAMERA_OFFER)
    assert camera is not None and camera.scan_id is None
    board.close_offer(ids["other"])
    assert board.find_offer(ids["other"], ids["dog"]) is None
    board.refresh_name(ids["owner"])


def test_eraser(db: Db, ids: dict[str, str]) -> None:
    storage = FakeStorage()
    storage.objects[f"{ids['dog']}/{ids['photo']}.jpg"] = b"x"
    outcome = SupabaseDogEraser(db, storage).erase(ids["dog"])  # type: ignore[arg-type]
    assert outcome.finished and outcome.deleted["dogs"] == 1 and outcome.deleted["photos"] == 1
    assert storage.removed == [f"{ids['dog']}/{ids['photo']}.jpg"]
    assert db.one("select count(*) from dogs where id = %s", (ids["dog"],)) == 0


def test_photo_eraser(db: Db, ids: dict[str, str]) -> None:
    """sb26 on Postgres: the key photo and the last two stay; one other goes,
    row and object; a nose photo is not the owner's to remove here."""
    dog, key = ids["dog"], ids["photo"]
    for n, kind in (("b", "body"), ("c", "face"), ("n", "nose")):
        db.one(
            "insert into dog_photos (id, dog_id, type, storage_path, created_at)"
            " values (%s, %s, %s, %s, now() + make_interval(secs => %s))",
            (f"{key}{n}", dog, kind, f"{dog}/{key}{n}.jpg", ord(n)),
        )
    storage = FakeStorage()
    eraser = SupabasePhotoEraser(db, storage)  # type: ignore[arg-type]
    with pytest.raises(Conflict) as e:  # the oldest is the key while none is set
        eraser.erase(dog, key, 2)
    assert e.value.detail == {"reason": "key_photo"}
    with pytest.raises(NotFound):
        eraser.erase(dog, f"{key}n", 2)
    eraser.erase(dog, f"{key}b", 2)
    assert storage.removed == [f"{dog}/{key}b.jpg"]
    with pytest.raises(Conflict) as e:
        eraser.erase(dog, f"{key}c", 2)
    assert e.value.detail == {"reason": "too_few_photos", "minimum": 2}
    assert db.one("select count(*) from dog_photos where dog_id = %s", (dog,)) == 3


def test_notifier(db: Db, ids: dict[str, str]) -> None:
    tag = ids["dog"]
    cell = "".join(random.choices("0123456789bcdefghjkmnpqrstuvwxyz", k=5))  # this test's own
    db.one("delete from push_limits where key like %s", (f"%{cell}%",))
    db.one(
        "insert into map_pins (dog_id, cell, kind, name) values (%s, %s, 'street', 'B')",
        (ids["dog"], cell + "9q7"),
    )
    db.one(
        "insert into push_devices (token, user_id, platform) values (%s, %s, 'ios'), "
        " (%s, %s, 'ios'),"
        " (%s, %s, 'android')",
        (f"near-{tag}", ids["other"], f"own-{tag}", ids["owner"], f"andr-{tag}", ids["other"]),
    )
    db.one(
        "insert into push_cells (token, kind, cell) values (%s, 'nearNew', %s), "
        " (%s, 'nearSeen', %s),"
        " (%s, 'nearNew', %s)",
        (f"near-{tag}", cell, f"near-{tag}", cell, f"andr-{tag}", cell),
    )
    sender = RecordingSender(dead={f"own-{tag}"})
    n = SupabaseNotifier(db, sender)
    for _ in range(4):
        n.dog_added(ids["dog"])
    added = [s for s in sender.sent if s[1].kind == "nearNew"]
    assert len(added) == 2 and added[0][0] == [f"near-{tag}"]  # capped 2/day/user, iOS only
    assert added[0][1].body == "Someone added Bruno near your area. Say hi when you pass by."
    n.dog_picked(ids["dog"])
    n.dog_picked(ids["dog"])
    kinds = [s[1].kind for s in sender.sent[2:]]
    # The owner's one device was dead at the first send and is gone by the second pick.
    assert kinds == ["nearSeen", "dogScanned", "nearSeen"]
    assert db.one("select count(*) from push_devices where token = %s", (f"own-{tag}",)) == 0


def test_an_accounts_scans_of_a_day_are_its_receipts(db: Db, ids: dict[str, str]) -> None:
    board = SupabaseBoard(db)
    assert board.scans_today(ids["owner"]) == 0
    for n, hours in enumerate((0, 23, 25)):
        db.one(
            "insert into scan_receipts (scan_id, uid, created_at)"
            " values (%s, %s, now() - make_interval(hours => %s))",
            (f"day-{n}", ids["owner"], hours),
        )
    assert board.scans_today(ids["owner"]) == 2  # the third is older than a day
    assert board.scans_today(ids["other"]) == 0


def test_the_count_gives_its_connection_back_when_the_database_hangs(
    db: Db, ids: dict[str, str]
) -> None:
    import psycopg

    with psycopg.connect(DSN) as other:
        other.execute("lock table scan_receipts in access exclusive mode")
        began = time.monotonic()
        with pytest.raises(psycopg.errors.QueryCanceled):
            SupabaseBoard(db).scans_today(ids["owner"])
        assert time.monotonic() - began < 5  # not the 30 s any statement may take


def test_upkeep_report_alerts_once(db: Db, ids: dict[str, str]) -> None:
    import datetime as dt

    from app.admin.supa.upkeep import send_reports

    rid = f"r{ids['dog']}"
    db.one(
        "insert into reports (id, target_type, dog_id, body_snapshot, reason, reporter_id)"
        " values (%s, 'dog', %s, '', 'spam', %s)",
        (rid, ids["dog"], ids["other"]),
    )
    mails: list[tuple[str, str, str]] = []
    now = dt.datetime.now(dt.UTC)
    assert send_reports(db, lambda *m: mails.append(m), "proj", now=now) >= 1
    assert rid in mails[0][1] and "spam" in mails[0][0] and ids["other"] not in mails[0][1]
    send_reports(db, lambda *m: mails.append(m), "proj", now=now)
    assert all(rid not in m[1] for m in mails[1:])  # never twice


def test_a_note_deleted_before_its_push_is_not_pushed(db: Db, ids: dict[str, str]) -> None:
    dog, tag = ids["dog"], ids["dog"][1:]
    db.one("delete from push_queue")
    db.one(
        "insert into push_devices (token, user_id, platform, comments)"
        " values (%s, %s, 'ios', true)",
        (f"note-{tag}", ids["owner"]),
    )
    for note, body in ((f"a{tag}", "Asleep by the gate"), (f"b{tag}", "My number is 12345")):
        db.one(
            "insert into comments (id, dog_id, body, author_id, author_name)"
            " values (%s, %s, %s, %s, 'Ravi')",
            (note, dog, body, ids["other"]),
        )
    db.one("update comments set body = '', deleted_at = now() where id = %s", (f"b{tag}",))
    sender = RecordingSender()
    assert drain_queue(db, sender) == 1
    assert [p.body for _, p in sender.sent] == ["“Asleep by the gate”"]
    assert db.one("select count(*) from push_queue where sent_at is null") == 0


def test_notes_go_before_recaps_and_one_run_takes_them_all(db: Db, ids: dict[str, str]) -> None:
    import datetime as dt

    noon = dt.datetime(2026, 12, 21, 6, 30, tzinfo=dt.UTC)  # 12:00 in India: no quiet hours
    db.one("delete from push_queue")
    db.one(
        "insert into push_queue (kind, user_id, payload)"
        " select 'weeklyRecap', %s, '{\"spotted\": 1}' from generate_series(1, 150)",
        (ids["other"],),
    )
    db.one(
        "insert into push_queue (kind, user_id, dog_id, payload)"
        ' values (\'dogNote\', %s, %s, \'{"dogName": "Bruno", "snippet": "Hi"}\')',
        (ids["owner"], ids["dog"]),
    )
    db.one(
        "insert into push_devices (token, user_id, platform, comments)"
        " values (%s, %s, 'ios', true)",
        (f"first-{ids['dog']}", ids["owner"]),
    )
    sender = RecordingSender()
    assert drain_queue(db, sender, now=noon, limit=1) == 1  # the last one in, the first out
    assert [p.kind for _, p in sender.sent] == ["dogNote"]
    drain_queue(db, sender, now=noon)
    assert db.one("select count(*) from push_queue where sent_at is null") == 0


def test_upkeep_signups_from_the_watermark(db: Db, ids: dict[str, str]) -> None:
    import datetime as dt

    from app.admin.supa.upkeep import send_signups

    db.one("delete from upkeep_state where key = 'signups'")
    mails: list[tuple[str, str, str]] = []
    start = dt.datetime.now(dt.UTC) - dt.timedelta(minutes=1)
    assert send_signups(db, lambda *m: mails.append(m), now=start) == 0  # first run: watermark
    uid = str(uuid.uuid4())
    db.one(
        'insert into auth.users (id, raw_app_meta_data) values (%s, \'{"provider":"apple"}\')',
        (uid,),
    )
    db.one("insert into profiles (id, display_name) values (%s, 'Zoya')", (uid,))
    assert send_signups(db, lambda *m: mails.append(m), now=start) >= 1
    assert "signed in with Apple, no dog added yet" in mails[-1][1] and "Zoya" not in mails[-1][1]
    assert send_signups(db, lambda *m: mails.append(m), now=start) == 0


def test_upkeep_notices_leave_room_for_other_mail(db: Db, ids: dict[str, str]) -> None:
    import datetime as dt

    from app.admin.supa.upkeep import send_reports, send_signups

    db.one("delete from upkeep_state")
    mails: list[tuple[str, str, str]] = []
    now = dt.datetime.now(dt.UTC)

    def report(n: int) -> str:
        rid = f"r{n}{ids['dog']}"
        db.one(
            "insert into reports (id, target_type, dog_id, body_snapshot, reason, reporter_id)"
            " values (%s, 'dog', %s, '', 'spam', %s)",
            (rid, ids["dog"], ids["other"]),
        )
        return rid

    def reports(after: dt.timedelta) -> int:
        return send_reports(db, lambda *m: mails.append(m), "proj", now=now + after)

    report(1)
    assert reports(dt.timedelta(0)) >= 1  # the first goes at once
    second = report(2)
    assert reports(dt.timedelta(minutes=30)) == 0  # the next one waits its turn
    assert reports(dt.timedelta(hours=2)) == 1 and second in mails[-1][1]  # and is not lost

    def signups(after: dt.timedelta) -> int:
        return send_signups(db, lambda *m: mails.append(m), now=now + after)

    def person() -> None:
        uid = str(uuid.uuid4())
        db.one("insert into auth.users (id) values (%s)", (uid,))
        db.one("insert into profiles (id, display_name) values (%s, 'Zoya')", (uid,))

    db.one("insert into upkeep_state (key, at) values ('signups', now())")
    person()
    assert signups(dt.timedelta(0)) == 1
    person()
    person()
    assert signups(dt.timedelta(hours=2)) == 0
    assert signups(dt.timedelta(hours=4)) == 2


def test_a_notice_that_did_not_go_is_tried_at_the_next_run(db: Db, ids: dict[str, str]) -> None:
    import datetime as dt

    from app.admin.supa.upkeep import send_reports

    db.one("delete from upkeep_state")
    db.one(
        "insert into reports (id, target_type, dog_id, body_snapshot, reason, reporter_id)"
        " values (%s, 'dog', %s, '', 'spam', %s)",
        (f"r{ids['dog']}", ids["dog"], ids["other"]),
    )
    now = dt.datetime.now(dt.UTC)

    def down(*_m: str) -> None:
        raise RuntimeError("Resend 503")

    with pytest.raises(RuntimeError):
        send_reports(db, down, "proj", now=now)
    assert send_reports(db, lambda *_m: None, "proj", now=now + dt.timedelta(minutes=30)) >= 1


def test_upkeep_purge_and_drafts(db: Db, ids: dict[str, str]) -> None:
    from app.admin.supa.upkeep import drafts, purge

    dog = ids["dog"]
    db.one(
        "insert into reports (id, target_type, dog_id, body_snapshot, reason)"
        " values (%s, 'dog', %s, '', 'other')",
        (f"r{dog}", dog),
    )
    SupabaseDogEraser(db, FakeStorage()).erase(dog)  # type: ignore[arg-type]
    storage = FakeStorage()
    purge(db, storage, live=True)  # still held: the report is open
    assert db.one("select status from dogs where id = %s", (dog,)) == "deleted"
    db.one("update reports set handled_at = now() where id = %s", (f"r{dog}",))
    storage.objects[f"{dog}/{ids['photo']}.jpg"] = b"x"
    purge(db, storage, live=True)
    assert db.one("select count(*) from dogs where id = %s", (dog,)) == 0
    assert storage.removed == [f"{dog}/{ids['photo']}.jpg"]
    db.one(
        "insert into storage.objects (bucket_id, name, created_at) values"
        " ('dog-photos', %s, now() - interval '2 days'), ('dog-photos', %s, now())",
        (f"{dog}/old.jpg", f"{dog}/new.jpg"),
    )
    db.one(
        "insert into storage.objects (bucket_id, name, created_at) values"
        " ('dog-photos-held', %s, now() - interval '2 days')",
        (f"{dog}/oldheld.jpg",),
    )
    storage = FakeStorage()
    drafts(db, storage, live=True)
    assert f"{dog}/old.jpg" in storage.removed and f"{dog}/new.jpg" not in storage.removed
    assert f"{dog}/oldheld.jpg" in storage.removed_held


def test_hidden_bytes_leave_the_public_buckets(db: Db, ids: dict[str, str]) -> None:
    """Security review 12-11: a deleted dog's photos and a reported-away avatar stop being
    public at once (holds job, always on); unused avatars go with the drafts (M40)."""
    from app.admin.supa.photo_review import sweep_gone
    from app.admin.supa.upkeep import avatars

    dog, photo, owner, other = ids["dog"], ids["photo"], ids["owner"], ids["other"]
    # profiles.avatar_path must look like <uid>/<32 hex>.jpg
    shown, held, stale = (
        f"{owner}/{'a' * 32}.jpg",
        f"{owner}/{'b' * 32}.jpg",
        f"{other}/{'c' * 32}.jpg",
    )
    db.one("update dogs set status = 'deleted', deleted_at = now() where id = %s", (dog,))
    db.one(
        "insert into storage.objects (bucket_id, name, created_at) values"
        " ('dog-photos', %s, now()), ('avatars', %s, now() - interval '2 days'),"
        " ('avatars', %s, now() - interval '2 days'), ('avatars', %s, now() - interval '2 days')",
        (f"{dog}/{photo}.jpg", shown, held, stale),
    )
    db.one("update profiles set avatar_path = %s where id = %s", (shown, owner))
    db.one(
        "insert into reports (id, target_type, dog_id, author_id, body_snapshot, reason)"
        " values (%s, 'avatar', %s, %s, %s, 'other')",
        (f"a{dog}", dog, owner, held),
    )
    storage = FakeStorage()
    storage.objects[f"{dog}/{photo}.jpg"] = b"x"
    storage.avatars.update({shown: b"s", held: b"h", stale: b"t"})

    sweep_gone(db, storage)
    assert f"{dog}/{photo}.jpg" in storage.held and f"{dog}/{photo}.jpg" not in storage.objects
    assert storage.held.get(f"avatars/{held}") == b"h" and held not in storage.avatars
    assert shown in storage.avatars and stale in storage.avatars

    db.one(
        "insert into storage.objects (bucket_id, name) values ('dog-photos-held', %s)",
        (f"avatars/{held}",),
    )
    avatars(db, storage, live=True)
    assert stale in storage.removed_avatars and shown not in storage.removed_avatars
    assert f"avatars/{held}" not in storage.removed_held  # its report is open
    db.one("update reports set handled_at = now() where id = %s", (f"a{dog}",))
    avatars(db, storage, live=True)
    assert f"avatars/{held}" in storage.removed_held


def test_claim_moves_a_guest_and_refuses_a_signed_in_account(db: Db, ids: dict[str, str]) -> None:
    """The real Claimer against the real SQL (the route's 500 of 2026-12-10 came from
    indexing Db.one's scalar)."""
    tag = uuid.uuid4().hex[:8]
    guest, apple, new = (str(uuid.uuid4()) for _ in range(3))
    db.one(
        "insert into auth.users (id, is_anonymous, raw_app_meta_data) values"
        " (%s, true, jsonb_build_object('legacy_uid', %s::text)),"
        " (%s, false, jsonb_build_object('legacy_uid', %s::text)), (%s, false, '{}')",
        (guest, f"fbG{tag}", apple, f"fbA{tag}", new),
    )
    db.one("update dogs set registered_by = %s where id = %s", (guest, ids["dog"]))
    claimer = Claimer(db, "unused")
    moved = claimer.claim(f"fbG{tag}", new)
    assert isinstance(moved, int) and moved >= 1
    assert db.one("select registered_by::text from dogs where id = %s", (ids["dog"],)) == new
    assert claimer.claim(f"fbG{tag}", new) == 0  # idempotent
    assert claimer.claim(f"fbNobody{tag}", new) == 0
    assert claimer.claim(f"fbA{tag}", new) == -1  # has its own sign-in: 409


def test_embeddings_read_exactly_under_hosted_float_output(db: Db, ids: dict[str, str]) -> None:
    """The hosted server runs with extra_float_digits = 0, which prints real[] with 6
    digits; the index must still get the stored float32 values exactly."""
    import struct

    def f32(x: float) -> float:
        return struct.unpack("f", struct.pack("f", x))[0]

    db.one("set extra_float_digits = 0")
    vec = [f32(x) for x in (1 / 3, 0.1234567, -2.718281, 1e-7)]
    store = _store(db)
    store.write_photo_embedding(
        ids["dog"], ids["photo"], embedding=vec, embedding_model_id="m-f32", quality=Q
    )
    got = [v for p, _, v in store.iter_active_embeddings("m-f32") if p == ids["photo"]]
    assert [[f32(x) for x in v] for v in got] == [vec]  # the index keeps float32
    seen: list[Any] = []
    store.watch_index("m-f32", on_photos=seen.extend, on_dogs=lambda _: None).close()
    assert [[f32(x) for x in c.vector] for c in seen if c.photo_id == ids["photo"]] == [vec]


def _jpeg(colour: tuple[int, int, int]) -> bytes:
    from io import BytesIO

    from PIL import Image

    buf = BytesIO()
    Image.new("RGB", (32, 32), colour).save(buf, format="JPEG")
    return buf.getvalue()


def test_photo_store_put_and_check(db: Db, ids: dict[str, str]) -> None:
    """ADR-0052: the service writes the check and the object; a held photo's
    object goes to the private bucket; a refused one is recorded, never stored."""
    from app.admin.supa.photos import SupabasePhotoStore

    storage = FakeStorage()
    store = SupabasePhotoStore(db, storage)  # type: ignore[arg-type]
    dog, owner = ids["dog"], ids["owner"]
    new = f"{ids['photo']}x"
    assert store.upload_check(owner, dog, new) is None
    assert store.upload_check(ids["other"], dog, new) == "not-your-dog"
    assert store.upload_check(owner, dog, ids["photo"]) == "exists"
    store.put(owner, dog, new, b"j", verdict="held", score=0.5, model_id="nsfw-stub")
    assert storage.held == {f"{dog}/{new}.jpg": b"j"} and not storage.objects
    store.put(owner, dog, new, b"k", verdict="ok", score=0.01, model_id="nsfw-stub")
    assert storage.objects == {f"{dog}/{new}.jpg": b"k"} and not storage.held
    assert db.one("select verdict from photo_checks where photo_id = %s", (new,)) == "ok"
    store.put(owner, dog, new, b"r", verdict="rejected", score=0.97, model_id="nsfw-stub")
    assert db.one("select verdict from photo_checks where photo_id = %s", (new,)) == "rejected"
    store.vouch_images(owner, [("ab" * 32, 0.01)])
    assert db.one("select score from image_checks where sha256 = %s", ("ab" * 32,)) == 0.01


def test_held_photo_leaves_the_index_and_review_brings_it_back(db: Db, ids: dict[str, str]) -> None:
    from app.admin.supa import photo_review as pr

    storage = FakeStorage()
    store = _store(db, storage)
    dog, key = ids["dog"], ids["photo"]
    other = f"{key}b"
    db.one(
        "insert into dog_photos (id, dog_id, type, storage_path, created_at)"
        " values (%s, %s, 'body', %s, now() + interval '1 second')",
        (other, dog, f"{dog}/{other}.jpg"),
    )
    for p in (key, other):
        storage.objects[f"{dog}/{p}.jpg"] = b"jpeg"
        store.write_photo_embedding(
            dog, p, embedding=[0.5] * 4, embedding_model_id="m-h", quality=Q
        )
    assert pr.hold(db, storage, other)
    assert [p for p, _, _ in store.iter_active_embeddings("m-h")] == [key]
    assert [p for d, p, _ in store.iter_indexable_photos() if d == dog] == [key]
    assert storage.held == {f"{dog}/{other}.jpg": b"jpeg"}  # swept out of public
    assert store.fetch_image(f"dogs/{dog}/photos/{other}.jpg") == b"jpeg"
    held = pr.list_holds(db)
    assert [(r[0], r[3]) for r in held if r[1] == dog] == [(other, "admin")]
    assert pr.pending(db) >= 1 and pr.pending(db) == 0
    assert pr.approve(db, storage, other)
    assert f"{dog}/{other}.jpg" in storage.objects and not storage.held
    assert sorted(p for p, d, _ in store.iter_active_embeddings("m-h") if d == dog) == [key, other]
    assert not pr.approve(db, storage, other)  # not held any more
    pr.remove(db, storage, other)
    assert db.one("select count(*) from dog_photos where id = %s", (other,)) == 0
    assert f"{dog}/{other}.jpg" in storage.removed


def test_scan_holds_only_what_it_flags(db: Db, ids: dict[str, str]) -> None:
    """The backfill: read-only without --apply; with it a flagged photo is held,
    and a flagged hero holds the key photo (which hides hero and thumbnail)."""
    import base64

    from app.admin.supa import photo_review as pr
    from app.pipeline.nsfw import StubNsfw

    storage = FakeStorage()
    dog, key = ids["dog"], ids["photo"]
    bad = f"{key}r"
    db.one(
        "insert into dog_photos (id, dog_id, type, storage_path) values (%s, %s, 'body', %s)",
        (bad, dog, f"{dog}/{bad}.jpg"),
    )
    storage.objects[f"{dog}/{key}.jpg"] = _jpeg((20, 120, 40))
    storage.objects[f"{dog}/{bad}.jpg"] = _jpeg((230, 20, 20))
    db.one("set session_replication_role = replica")  # an old hero, written before the check
    try:
        db.one(
            "update dogs set primary_photo_id = %s, photo_base64 = %s where id = %s",
            (key, base64.b64encode(_jpeg((230, 220, 20))).decode(), dog),
        )
    finally:
        db.one("set session_replication_role = origin")
    lines: list[str] = []
    kw = {"hold_at": 0.25, "reject_at": 0.85, "out": lines.append}
    counts = pr.scan(db, storage, StubNsfw(), apply=False, **kw)
    assert counts["flagged"] >= 2 and counts["held"] == 0
    assert not db.one("select count(*) from photo_holds where dog_id = %s", (dog,))
    pr.scan(db, storage, StubNsfw(), apply=True, **kw)
    held = {r[0] for r in db.all("select photo_id from photo_holds where dog_id = %s", (dog,))}
    assert held == {key, bad}
    assert db.one("select photo_base64 is null from dogs where id = %s", (dog,))
    assert f"{dog}/{bad}.jpg" in storage.held and f"{dog}/{bad}.jpg" not in storage.objects
    # nothing deleted
    assert db.one("select count(*) from dog_photos where dog_id = %s", (dog,)) == 2
