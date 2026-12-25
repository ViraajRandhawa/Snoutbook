"""The Firestore -> Supabase move (app/admin/supa/migrate.py). The mapping tests run
everywhere; the load tests need SB_TEST_DSN (a Postgres with supabase/migrations applied,
as superuser: the load turns triggers off)."""

from __future__ import annotations

import base64
import datetime as dt
import os
import uuid
from pathlib import Path
from typing import Any

import pytest

from app.admin.supa import migrate as m

DSN = os.environ.get("SB_TEST_DSN", "")
JPEG = b"\xff\xd8\xff\xe0" + b"x" * 64
T0 = dt.datetime(2026, 11, 2, 9, 30, 15, 123456, tzinfo=dt.UTC)


def t(minutes: int = 0) -> dict[str, str]:
    return m.encode(T0 + dt.timedelta(minutes=minutes))


def export(run: str = "") -> dict[str, Any]:
    """A small export with one of everything; ``run`` keeps two loads' ids apart."""
    dog, dog2, gone = f"dogA{run}", f"dogB{run}", f"dogGone{run}"
    alice, bob, guest = f"fbAlice{run}", f"fbBob{run}", f"fbGuest{run}"
    emb = [0.1, 0.2, 0.30000001]
    return {
        "exported_at": T0.isoformat(),
        "auth": [
            {
                "uid": alice,
                "email": f"a{run}@example.com",
                "email_verified": True,
                "created": 1761000000000,
                "claims": {"admin": True, "other": 1},
                "providers": [
                    {"provider": "google.com", "sub": f"g-{run}", "email": f"a{run}@example.com"}
                ],
            },
            {
                "uid": bob,
                "email": f"b{run}@example.com",
                "email_verified": False,
                "created": None,
                "claims": {},
                "providers": [
                    {
                        "provider": "password",
                        "sub": f"b{run}@example.com",
                        "email": f"b{run}@example.com",
                    }
                ],
            },
        ],
        "collections": {
            "users": {
                alice: {"displayName": "Alice", "createdAt": t()},
                bob: {"displayName": "Bob", "createdAt": t(1)},
                guest: {"createdAt": t(2)},
            },
            "private": {f"users/{alice}/consent": {"adultConfirmedAt": t(3)}},
            "blocks": {f"users/{alice}/{bob}": {"createdAt": t(4)}},
            "dogs": {
                dog: {
                    "name": "Bruno",
                    "status": "active",
                    "sex": "male",
                    "ageBand": "adult",
                    "earNotch": "yes",
                    "collar": "no",
                    "temperamentTags": ["friendly"],
                    "approxLocation": {"geohash": "tdr1v"},
                    "kind": "street",
                    "placeSource": "typed",
                    "placeConfidence": "medium",
                    "placeEvidence": {"source": "photo", "geohash": "tdr1y"},
                    "keyPhotoCrop": {"x": 0, "y": 0, "w": 1, "h": 0.75},
                    "breedEstimate": {
                        "top": [{"label": "indie", "confidence": 0.8}],
                        "indieOrMix": True,
                        "modelId": "m",
                    },
                    "primaryPhotoId": f"p1{run}",
                    "photoBase64": "abc",
                    "nosePrintStatus": "skipped",
                    "registeredBy": alice,
                    "createdAt": t(5),
                    "updatedAt": t(6),
                },
                dog2: {
                    "name": "Kalu",
                    "status": "archived",
                    "sex": "female",
                    "ageBand": "puppy",
                    "earNotch": "no",
                    "registeredBy": guest,
                    "createdAt": t(7),
                    "archivedAt": t(8),
                },
            },
            "photos": {
                f"dogs/{dog}/p1{run}": {
                    "type": "body",
                    "inlineData": base64.b64encode(JPEG).decode(),
                    "uploadedBy": alice,
                    "createdAt": t(5),
                    "embedding": emb,
                    "embeddingModelId": "megadesc-t-v1",
                    "crop": {"x": 0, "y": 0, "w": 1, "h": 0.75},
                    "quality": {"dogConfidence": 0.9},
                },
                f"dogs/{dog}/pDraft{run}": {
                    "type": "body",
                    "draft": True,
                    "uploadedBy": alice,
                    "inlineData": base64.b64encode(JPEG).decode(),
                },
                f"dogs/{gone}/pOrphan{run}": {
                    "type": "body",
                    "uploadedBy": alice,
                    "inlineData": base64.b64encode(JPEG).decode(),
                },
                f"dogs/{dog2}/p2{run}": {
                    "type": "face",
                    "uploadedBy": "",
                    "inlineData": base64.b64encode(JPEG).decode(),
                },
            },
            "comments": {
                f"dogs/{dog}/c1{run}": {
                    "body": "good boy",
                    "authorId": bob,
                    "authorName": "Bob",
                    "createdAt": t(9),
                },
                f"dogs/{dog}/c2{run}": {
                    "body": "",
                    "authorId": "",
                    "authorName": "a neighbor",
                    "createdAt": t(10),
                    "deletedAt": t(11),
                },
            },
            "mapPins": {
                dog: {
                    "cell": "tdr1v9q7",
                    "kind": "street",
                    "name": "Bruno",
                    "thumb": "xyz",
                    "seenAt": t(12),
                    "expireAt": t(99),
                }
            },
            "reports": {
                f"r{run}": {
                    "targetType": "comment",
                    "dogId": dog,
                    "commentId": f"c1{run}",
                    "authorId": bob,
                    "bodySnapshot": "good boy",
                    "reason": "spam",
                    "reporterId": alice,
                    "createdAt": t(13),
                    "expireAt": t(14),
                }
            },
            "reportAlerts": {f"r{run}": {"sentAt": t(15), "expireAt": t(16)}},
            "scans": {
                f"s{run}": {
                    "scannedBy": guest,
                    "createdAt": t(17),
                    "outcome": "match",
                    "matchedDogId": dog,
                    "candidates": [{"dogId": dog, "score": 0.9}],
                    "band": "high",
                }
            },
            "scores": {
                alice: {
                    "points": 12,
                    "met": 2,
                    "added": 1,
                    "weekKey": "2026-W45",
                    "weekPoints": 3,
                    "name": "Alice",
                    "hadHiddenName": True,
                    "addDay": "2026-11-02",
                    "addDayCount": 1,
                    "updatedAt": t(18),
                }
            },
            "dogScores": {
                dog: {
                    "scans": 4,
                    "weekKey": "2026-W45",
                    "weekScans": 1,
                    "name": "Bruno",
                    "kind": "street",
                    "updatedAt": t(19),
                }
            },
            "dogScanDays": {
                f"{dog}_{guest}": {
                    "dogId": dog,
                    "uid": guest,
                    "day": "2026-11-02",
                    "week": "2026-W45",
                    "at": t(20),
                    "scanId": "s",
                    "prev": {"day": "2026-11-01", "at": t(-1440)},
                }
            },
            "meets": {
                f"{guest}_{dog}": {
                    "uid": guest,
                    "dogId": dog,
                    "at": t(21),
                    "week": "2026-W45",
                    "first": True,
                },
                f"{guest}_{gone}": {"uid": guest, "dogId": gone, "at": t(21)},
            },
            "adds": {
                dog: {
                    "uid": alice,
                    "dogId": dog,
                    "at": t(5),
                    "week": "2026-W45",
                    "day": "2026-11-02",
                    "counted": True,
                }
            },
            "scanReceipts": {
                f"s{run}": {
                    "uid": guest,
                    "rows": {dog: {"score": 0.9, "rank": 0}},
                    "breedTop3": ["indie"],
                    "pipelineVersion": "v1",
                    "cropSha256": "ab",
                    "createdAt": t(17),
                    "expireAt": t(1457),
                }
            },
            "scanConfirmations": {
                f"s{run}": {
                    "dogId": dog,
                    "confirmerUid": guest,
                    "ownerUid": alice,
                    "answer": "yes",
                    "status": "approved",
                    "crop": m.encode(JPEG),
                    "scan": {"score": 0.9, "at": t(17)},
                    "pick": {"shownCount": 3, "pickedIndex": 0},
                    "trainingOk": True,
                    "createdAt": t(17),
                    "reviewedBy": alice,
                    "reviewedAt": t(30),
                }
            },
            "breeds": {f"indie{run}": {"name": "Indie", "aliases": ["desi"]}},
        },
    }


def test_legacy_ids_are_stable() -> None:
    assert m.legacy_user_id("abc") == m.legacy_user_id("abc") != m.legacy_user_id("abd")
    assert m.legacy_user_id("abc").version == 5


def test_build_maps_every_collection() -> None:
    plan = m.build(export())
    n = {k: len(v) for k, v in plan.rows.items()}
    assert n["profiles"] == 2  # the guest has no display name
    assert n["dogs"] == 2 and n["dog_photos"] == 2 and n["meets"] == 1
    assert plan.skipped == {
        "profile without a valid display name": 1,
        "draft photo": 1,
        "dog_photos row of a dog that is not moving": 1,
        "meets row of a dog that is not moving": 1,
    }
    assert sorted(plan.photos) == ["dogA/p1.jpg", "dogB/p2.jpg"]
    dog = next(r for r in plan.rows["dogs"] if r["id"] == "dogA")
    assert dog["registered_by"] == m.legacy_user_id("fbAlice")
    assert dog["approx_geohash"] == "tdr1v" and dog["created_at"] == T0 + dt.timedelta(minutes=5)
    photo = next(r for r in plan.rows["dog_photos"] if r["id"] == "p1")
    assert photo["embedding"][2] == pytest.approx(0.3) and photo["embedding"][2] != 0.30000001
    assert next(r for r in plan.rows["dog_photos"] if r["id"] == "p2")["uploaded_by"] is None
    conf = plan.rows["scan_confirmations"][0]
    assert (
        conf["crop"] == JPEG and conf["scan"]["at"] == (T0 + dt.timedelta(minutes=17)).isoformat()
    )
    assert conf["reviewed_by"] == str(m.legacy_user_id("fbAlice"))


def test_users_get_identities_from_the_auth_export() -> None:
    plan = m.build(export())
    alice, bob, guest = (plan.users[u] for u in ("fbAlice", "fbBob", "fbGuest"))
    assert alice["identities"] == [{"provider": "google", "sub": "g-", "email": "a@example.com"}]
    assert alice["claims"] == {"admin": True} and not alice["anonymous"]
    assert bob["email_login"] and bob["email"] == "b@example.com" and not bob["verified"]
    assert guest["anonymous"] and guest["email"] is None


def test_no_auth_export_means_placeholders() -> None:
    data = export()
    data["auth"] = None
    plan = m.build(data)
    assert all(u["anonymous"] for u in plan.users.values())


def test_identitytoolkit_auth_export() -> None:
    raw = {
        "users": [
            {
                "localId": "fbApple",
                "email": "x@privaterelay.appleid.com",
                "emailVerified": True,
                "createdAt": "1700000000000",
                "providerUserInfo": [
                    {"providerId": "apple.com", "rawId": "001.abc", "federatedId": "001.abc"}
                ],
            },
            {
                "localId": "fbPw",
                "email": "p@example.com",
                "passwordHash": "secret",
                "salt": "s",
                "customAttributes": '{"admin": true, "other": 1}',
                "providerUserInfo": [{"providerId": "password", "rawId": "p@example.com"}],
            },
            {"localId": "fbAnon", "createdAt": "1700000000001"},
        ],
        "hashConfig": {"algorithm": "SCRYPT"},
    }
    auth = m.auth_from_identitytoolkit(raw)
    assert all("passwordHash" not in str(a) and "secret" not in str(a) for a in auth)
    data = export()
    data["auth"] = auth
    plan = m.build(data)
    apple, pw, anon = (plan.users[u] for u in ("fbApple", "fbPw", "fbAnon"))
    assert (
        apple["identities"] == [{"provider": "apple", "sub": "001.abc", "email": None}]
        and not apple["anonymous"]
    )
    assert apple["created"] == dt.datetime.fromtimestamp(1_700_000_000, dt.UTC)
    assert pw["email_login"] and pw["claims"] == {"admin": True}
    assert anon["anonymous"]


def test_encode_round_trip() -> None:
    v = m.encode({"a": T0, "b": b"\x00\x01", "c": [1, 2.5, None]})
    assert m.ts(v["a"]) == T0 and m.blob(v["b"]) == b"\x00\x01" and v["c"] == [1, 2.5, None]
    assert m.js(v) == {"a": T0.isoformat(), "b": "AAE=", "c": [1, 2.5, None]}


@pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")
def test_load_writes_checks_and_reruns(tmp_path: Path) -> None:
    import psycopg

    run = uuid.uuid4().hex[:6]
    plan = m.build(export(run))
    store = m.DirStorage(tmp_path)
    with psycopg.connect(DSN) as conn:
        out = m.load(conn, store, plan)
        assert all(r["ok"] for r in out["tables"].values()), out
        assert (tmp_path / f"dogA{run}/p1{run}.jpg").read_bytes() == JPEG
        with conn.cursor() as cur:
            cur.execute("select created_at from profiles where legacy_uid = %s", (f"fbAlice{run}",))
            assert cur.fetchone()[0] == T0  # the created_at trigger stayed off
            cur.execute(  # the place check goes to its own table, never on the dog's row
                "select d.place_evidence, c.evidence->>'geohash' from dogs d"
                " join dog_place_checks c on c.dog_id = d.id where d.id = %s",
                (f"dogA{run}",),
            )
            assert cur.fetchone() == (None, "tdr1y")
            cur.execute("select count(*) from change_log where id = %s", (f"dogA{run}",))
            assert cur.fetchone()[0] == 0
            cur.execute(
                "select provider from auth.identities where provider_id = %s", (f"g-{run}",)
            )
            assert cur.fetchone()[0] == "google"
            cur.execute(
                "select raw_app_meta_data from auth.users where id = %s",
                (m.legacy_user_id(f"fbAlice{run}"),),
            )
            assert cur.fetchone()[0]["admin"] is True

        again = m.load(conn, store, m.build(export(run)))  # idempotent
        assert again["tables"] == out["tables"]
        assert m.verify(conn, plan)["orphans"] == []

        # the guest claims: a new anonymous user gets the rows
        new = uuid.uuid4()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute("insert into auth.users (id, is_anonymous) values (%s, true)", (new,))
            cur.execute("select public.claim_legacy_account(%s, %s)", (f"fbGuest{run}", new))
            assert cur.fetchone()[0] >= 5
            cur.execute("select registered_by from dogs where id = %s", (f"dogB{run}",))
            assert cur.fetchone()[0] == new


@pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")
def test_a_bad_row_rolls_everything_back(tmp_path: Path) -> None:
    import psycopg

    run = uuid.uuid4().hex[:6]
    data = export(run)
    data["collections"]["dogs"][f"dogA{run}"]["sex"] = "robot"  # fails a CHECK
    with psycopg.connect(DSN) as conn:
        with pytest.raises(psycopg.errors.CheckViolation):
            m.load(conn, m.DirStorage(tmp_path), m.build(data))
        with conn.cursor() as cur:
            cur.execute("select count(*) from profiles where legacy_uid = %s", (f"fbAlice{run}",))
            assert cur.fetchone()[0] == 0
