"""BACKEND=supabase pieces that need no database (ADR-0049)."""

from __future__ import annotations

import datetime as dt
import json
from typing import Any

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from app.admin.push import Push
from app.admin.supa import auth
from app.admin.supa.board import SupabaseBoard
from app.admin.supa.push import ApnsSender
from app.admin.supa.storage import object_name
from app.admin.supa.store import (
    APPLY_TRIES,
    ChangeLogWatch,
    confirmation_doc,
    dog_meta_from_row,
)
from app.search.sync import DogChange, PhotoChange

URL = "https://example.supabase.co"


def _pem(key: ec.EllipticCurvePrivateKey) -> str:
    return key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()


def test_object_name_maps_only_the_canonical_path() -> None:
    assert object_name("dogs/d1/photos/p1.jpg") == "d1/p1.jpg"
    for bad in (
        "d1/p1.jpg",
        "dogs/d1/photos/p1.png",
        "dogs//photos/p1.jpg",
        "dogs/../photos/x.jpg",
        "dogs/d1/other/p1.jpg",
        "dogs/d1/photos/.jpg",
    ):
        assert object_name(bad) is None, bad


def test_dog_meta_from_row_reads_like_a_dog_document() -> None:
    est = {"top": [{"label": "Indie", "confidence": 0.8}], "indieOrMix": True}
    meta = dog_meta_from_row(("active", None, "tdr1v", None, est, "street", "u1"))
    assert meta.active and meta.geohash == "tdr1v" and meta.indie_or_mix and meta.registrant == "u1"
    assert not dog_meta_from_row(
        ("active", dt.datetime.now(dt.UTC), None, None, None, None, None)
    ).active
    assert not dog_meta_from_row(("deleted", None, None, None, None, None, None)).active


def test_confirmation_doc_has_pick_only_when_there_is_one() -> None:
    now = dt.datetime.now(dt.UTC)
    assert "pick" not in confirmation_doc(("d1", now, None, None, False, None))
    assert confirmation_doc(("d1", now, None, None, True, True))["pick"] is True


class FakeDb:
    def __init__(self, answers: list[Any]) -> None:
        self.answers = answers
        self.calls: list[tuple[str, Any]] = []

    def one(self, sql: str, params: Any = ()) -> Any:
        if "to_regclass" in sql:  # a schema from before photo safety (ADR-0052)
            return False
        self.calls.append((sql, params))
        return self.answers.pop(0)

    def all(self, sql: str, params: Any = ()) -> list[Any]:
        self.calls.append((sql, params))
        return self.answers.pop(0)


def test_board_maps_function_results() -> None:
    db = FakeDb([{"dog_id": "d1", "points": 10, "first": True}, None, {"scan_id": None}, 3])
    board = SupabaseBoard(db)  # type: ignore[arg-type]
    meet = board.record_meet("u", "d1", None, "s")
    assert (meet.dog_id, meet.points, meet.first) == ("d1", 10, True)  # type: ignore[union-attr]
    assert board.undo_pick("u", "s") is None
    offer = board.find_offer("u", "d1")
    assert offer is not None and offer.scan_id is None
    assert board.record_add("u", "d1") == 3
    assert db.calls[0][0] == "select public.board_record_meet(%s, %s, %s, %s)"


def test_board_names_a_scan_only_when_there_is_one() -> None:
    # The 2-argument calls work before and after the M12 migration (p_scan defaults
    # to null), so a service deployed first doesn't break the board.
    db = FakeDb([None, None, None, None])
    board = SupabaseBoard(db)  # type: ignore[arg-type]
    board.find_offer("u", "d1")
    board.find_offer("u", "d1", "s1")
    board.close_offer("u")
    board.close_offer("u", "s1")
    assert db.calls == [
        ("select public.board_find_offer(%s, %s)", ("u", "d1")),
        ("select public.board_find_offer(%s, %s, %s)", ("u", "d1", "s1")),
        ("select public.board_close_offer(%s)", ("u",)),
        ("select public.board_close_offer(%s, %s)", ("u", "s1")),
    ]


def _watch(db: FakeDb, seen: dict[str, list[Any]]) -> ChangeLogWatch:
    return ChangeLogWatch(
        db,  # type: ignore[arg-type]
        "m1",
        on_photos=seen.setdefault("photos", []).extend,
        on_dogs=seen.setdefault("dogs", []).extend,
        stats=None,
        on_confirmations=None,
        on_pinned_pets=None,
        poll_seconds=1,
    )


def test_poll_applies_each_change_once_and_reads_rows_as_they_are_now() -> None:
    seen: dict[str, list[Any]] = {}
    db = FakeDb(
        [
            [(5, "dog_photos", "p1", "d1"), (6, "dogs", "d2", "d2")],
            [],  # d2 is gone (dogs are read first)
            [("p1", "d1", [0.5, 0.5])],
            [(5, "dog_photos", "p1", "d1"), (6, "dogs", "d2", "d2")],  # same window again
        ]
    )
    w = _watch(db, seen)
    assert w.poll_once() == 2
    assert seen["photos"] == [PhotoChange("p1", "d1", [0.5, 0.5])]
    assert seen["dogs"] == [DogChange("d2", None)]
    assert w.poll_once() == 0
    assert db.calls[-1][1][0] == 6  # the cursor moved past both


def test_poll_a_change_whose_read_failed_comes_back() -> None:
    seen: dict[str, list[Any]] = {}
    change = [(5, "dog_photos", "p1", "d1")]
    db = FakeDb([change, change, [("p1", "d1", [0.5, 0.5])]])
    w = _watch(db, seen)
    read, broken = db.all, True

    def flaky(sql: str, params: Any = ()) -> Any:
        if broken and "from dog_photos" in sql:
            raise OSError("connection lost")
        return read(sql, params)

    db.all = flaky  # type: ignore[method-assign]
    with pytest.raises(OSError):
        w.poll_once()
    broken = False
    assert w.poll_once() == 1
    assert seen["photos"] == [PhotoChange("p1", "d1", [0.5, 0.5])]


def test_poll_a_change_that_never_applies_does_not_hold_up_the_rest() -> None:
    seen: dict[str, list[Any]] = {}
    bad = (5, "dog_photos", "p1", "d1")
    db = FakeDb([[bad]] * APPLY_TRIES + [[bad, (6, "dogs", "d2", "d2")], []])
    w = _watch(db, seen)
    read = db.all

    def broken(sql: str, params: Any = ()) -> Any:
        if "from dog_photos" in sql:
            raise ValueError("bad row")
        return read(sql, params)

    db.all = broken  # type: ignore[method-assign]
    for _ in range(APPLY_TRIES - 1):
        with pytest.raises(ValueError):
            w.poll_once()
    w.poll_once()  # given up on
    assert w.poll_once() == 1
    assert seen["dogs"] == [DogChange("d2", None)]


def test_poll_late_commit_inside_the_window_is_not_lost() -> None:
    seen: dict[str, list[Any]] = {}
    db = FakeDb(
        [
            [(7, "dog_photos", "p2", "d1")],
            [],
            [(6, "dog_photos", "p3", "d1"), (7, "dog_photos", "p2", "d1")],
            [],
        ]
    )
    w = _watch(db, seen)
    w.poll_once()
    assert w.poll_once() == 1  # seq 6 became visible after 7
    assert seen["photos"][-1] == PhotoChange("p3", "d1", None)


def test_apns_sender_signs_and_reports_dead_tokens() -> None:
    key = ec.generate_private_key(ec.SECP256R1())
    sent: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(request)
        token = request.url.path.rsplit("/", 1)[1]
        if token == "gone":
            return httpx.Response(410, json={"reason": "Unregistered"})
        if token == "bad":
            return httpx.Response(400, json={"reason": "BadDeviceToken"})
        return httpx.Response(200)

    sender = ApnsSender(
        _pem(key),
        "KID",
        "TEAM",
        "com.snoutbook.app",
        client=httpx.Client(transport=httpx.MockTransport(handler)),
    )
    dead = sender.to_tokens(
        ["ok", "gone", "bad"], Push("dogScanned", "d1", "Someone met Bruno", "b")
    )
    assert dead == ["gone", "bad"]
    req = sent[0]
    assert req.headers["apns-topic"] == "com.snoutbook.app"
    assert req.headers["apns-collapse-id"] == "dogScanned_d1"
    claims = jwt.decode(
        req.headers["authorization"].split()[1], key.public_key(), algorithms=["ES256"]
    )
    assert claims["iss"] == "TEAM"
    body = json.loads(req.content)
    assert body["dogId"] == "d1" and body["aps"]["alert"]["title"] == "Someone met Bruno"


class _Jwks:
    def __init__(self, key: Any) -> None:
        self.key = key

    def get_signing_key_from_jwt(self, token: str) -> Any:
        return self


@pytest.fixture
def signer(monkeypatch: pytest.MonkeyPatch) -> Any:
    key = ec.generate_private_key(ec.SECP256R1())
    monkeypatch.setattr(auth, "_jwks", lambda url: _Jwks(key.public_key()))

    def sign(**over: Any) -> str:
        now = int(dt.datetime.now(dt.UTC).timestamp())
        claims = {
            "sub": "uuid-1",
            "aud": "authenticated",
            "iss": f"{URL}/auth/v1",
            "role": "authenticated",
            "exp": now + 600,
            **over,
        }
        return jwt.encode(
            {k: v for k, v in claims.items() if v is not None}, key, algorithm="ES256"
        )

    return sign


def test_verify_accepts_a_user_token(signer: Any) -> None:
    assert auth.verify(signer(), URL) == "uuid-1"


def test_verify_accepts_a_guest_like_firebase_does(signer: Any) -> None:
    assert auth.verify(signer(is_anonymous=True), URL) == "uuid-1"


@pytest.mark.parametrize(
    "over",
    [
        {"aud": "other"},
        {"iss": "https://evil/auth/v1"},
        {"exp": 1},
        {"role": "anon"},
        {"sub": None},
    ],
)
def test_verify_rejects(signer: Any, over: dict[str, Any]) -> None:
    with pytest.raises(jwt.InvalidTokenError):
        auth.verify(signer(**over), URL)


def test_verify_rejects_another_key(signer: Any) -> None:
    other = ec.generate_private_key(ec.SECP256R1())
    token = jwt.encode(
        {
            "sub": "x",
            "aud": "authenticated",
            "iss": f"{URL}/auth/v1",
            "exp": 2**31,
            "role": "authenticated",
        },
        other,
        algorithm="ES256",
    )
    with pytest.raises(jwt.InvalidTokenError):
        auth.verify(token, URL)


def test_deps_turn_a_bad_supabase_token_into_401(signer: Any) -> None:
    from starlette.requests import Request

    from app.config import Settings
    from app.deps import _verify_token
    from app.errors import Unauthenticated

    s = Settings(backend="supabase", supabase_url=URL, auth_enabled=True)

    def req(token: str) -> Request:
        return Request(
            {"type": "http", "headers": [(b"authorization", f"Bearer {token}".encode())]}
        )

    assert _verify_token(req(signer()), s) == "uuid-1"
    with pytest.raises(Unauthenticated):
        _verify_token(req(signer(aud="x")), s)


def test_report_email_names_no_one() -> None:
    from app.admin.supa.upkeep import compose_reports

    at = dt.datetime(2026, 12, 9, 6, 0, tzinfo=dt.UTC)
    rows = [(f"r{i}", at, "spam", "comment", "d1", "c1", "uid-x") for i in range(5)]
    subject, text = compose_reports(rows, "proj")
    assert subject == "Snoutbook: 5 new reports (5 spam)"
    assert "11:30 IST" in text and "comment c1" in text and "likely report spam" in text
    assert "uid-x" not in text


def test_one_failed_upkeep_job_does_not_stop_the_next(monkeypatch: pytest.MonkeyPatch) -> None:
    from types import SimpleNamespace

    from app.admin.supa import photo_review, push, upkeep

    settings = SimpleNamespace(
        resend_key_file="/nonexistent",
        mail_from="",
        reports_to="",
        signups_to="",
        supabase_url="https://x.supabase.co",
        upkeep_live=False,
        push_enabled=True,
    )
    ran: list[str] = []

    def purge(*_a: Any, **_k: Any) -> int:
        raise RuntimeError("storage is down")

    def job(name: str, result: Any) -> Any:  # noqa: ANN401
        def run(*_a: Any, **_k: Any) -> Any:  # noqa: ANN401
            ran.append(name)
            return result

        return run

    db = SimpleNamespace(one=lambda *_: True)
    monkeypatch.setattr("app.admin.supa.shared", lambda _s: (db, object()))
    monkeypatch.setattr("app.config.get_settings", lambda: settings)
    monkeypatch.setattr(upkeep, "purge", purge)
    monkeypatch.setattr(upkeep, "drafts", job("drafts", 0))
    monkeypatch.setattr(photo_review, "sweep", job("holds", 0))
    monkeypatch.setattr(photo_review, "sweep_gone", job("gone", (0, 0)))
    monkeypatch.setattr(push.ApnsSender, "from_settings", lambda _s: object())
    monkeypatch.setattr(push, "drain_queue", job("pushes", 0))
    assert upkeep.main(["all"]) == 1  # the missing mail key and the purge are still reported
    assert ran == ["drafts", "holds", "gone", "pushes"]


def test_resend_sender_raises_with_the_reason_not_the_key() -> None:
    from app.admin.supa.upkeep import resend_sender

    def handler(request: httpx.Request) -> httpx.Response:
        assert request.headers["idempotency-key"] == "k1"
        return httpx.Response(403, text="domain not verified")

    send = resend_sender(
        "re_secret", "a@x", "b@x", client=httpx.Client(transport=httpx.MockTransport(handler))
    )
    with pytest.raises(RuntimeError) as err:
        send("s", "t", "k1")
    assert "domain not verified" in str(err.value) and "re_secret" not in str(err.value)


def test_verify_allows_a_little_clock_skew(signer: Any) -> None:
    # Duet L33: a phone clock a few seconds ahead must not be a stray 401.
    now = int(dt.datetime.now(dt.UTC).timestamp())
    assert auth.verify(signer(iat=now + 20, nbf=now + 20), URL) == "uuid-1"
    assert auth.verify(signer(exp=now - 10), URL) == "uuid-1"
    with pytest.raises(jwt.InvalidTokenError):
        auth.verify(signer(exp=now - auth.LEEWAY_SECONDS - 60), URL)


def test_the_jwks_fetch_has_a_time_limit_and_caches_keys() -> None:
    # Security review L5: PyJWT's default is 30 s per fetch.
    auth._jwks.cache_clear()
    try:
        client = auth._jwks("https://example.invalid")
        assert client.timeout == 5
        assert hasattr(client.get_signing_key, "cache_info")  # cache_keys=True
    finally:
        auth._jwks.cache_clear()
