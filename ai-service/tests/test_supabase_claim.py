"""POST /v1/migrate/claim and the Firebase ID token check behind it (ADR-0049)."""

from __future__ import annotations

import datetime as dt
from typing import Any

import httpx
import jwt
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

from app.admin.supa import claim as claim_module
from app.admin.supa.claim import Claimer, firebase_uid
from tests.conftest import build_client

PROJECT = "pawid-app-dev2"
KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)


def _cert(key: rsa.RSAPrivateKey) -> str:
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "securetoken")])
    now = dt.datetime.now(dt.UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(1)
        .not_valid_before(now - dt.timedelta(days=1))
        .not_valid_after(now + dt.timedelta(days=1))
        .sign(key, hashes.SHA256())
    )
    return cert.public_bytes(serialization.Encoding.PEM).decode()


CERTS = {"k1": _cert(KEY)}


def token(key: rsa.RSAPrivateKey = KEY, kid: str = "k1", **over: Any) -> str:
    now = int(dt.datetime.now(dt.UTC).timestamp())
    claims = {
        "sub": "fbGuest",
        "aud": PROJECT,
        "iss": f"https://securetoken.google.com/{PROJECT}",
        "iat": now,
        "exp": now + 3600,
        **over,
    }
    body = {k: v for k, v in claims.items() if v is not None}
    return jwt.encode(body, key, algorithm="RS256", headers={"kid": kid})


def test_a_valid_token_gives_its_uid() -> None:
    assert firebase_uid(token(), PROJECT, lambda: CERTS) == "fbGuest"


@pytest.mark.parametrize(
    "over",
    [
        {"aud": "other-project"},
        {"iss": "https://securetoken.google.com/other"},
        {"exp": 1},
        {"sub": None},
        {"sub": ""},
        {"kid": "nope"},
        {"key": rsa.generate_private_key(public_exponent=65537, key_size=2048)},
    ],
)
def test_anything_else_is_refused(over: dict[str, Any]) -> None:
    with pytest.raises(jwt.InvalidTokenError):
        firebase_uid(token(**over), PROJECT, lambda: CERTS)


class ScalarDb:
    """Db.one's contract: the first column of the first row, a scalar (not the row)."""

    def __init__(self, value: int) -> None:
        self.value = value
        self.calls: list[tuple[str, Any]] = []

    def one(self, sql: str, params: Any = ()) -> int:  # noqa: ANN401
        self.calls.append((sql, params))
        return self.value


class FakeClaimer(Claimer):
    """The real Claimer over a stand-in Db; only the certificate fetch is faked."""

    def __init__(self, moved: int) -> None:
        self.db = ScalarDb(moved)
        super().__init__(self.db, PROJECT)

    def legacy_uid(self, firebase_token: str) -> str:
        return firebase_uid(firebase_token, PROJECT, lambda: CERTS)

    @property
    def calls(self) -> list[tuple[str, str]]:
        return [p for _, p in self.db.calls]


@pytest.mark.parametrize(("moved", "status"), [(7, 200), (0, 200), (-1, 409)])
def test_route(moved: int, status: int) -> None:
    client = build_client()
    fake = FakeClaimer(moved)
    client.app.state.claimer = fake  # type: ignore[attr-defined]
    r = client.post("/v1/migrate/claim", json={"firebaseIdToken": token()})
    assert r.status_code == status, r.text
    if status == 200:
        assert r.json() == {"claimed": moved}
    else:
        assert r.json()["error"]["code"] == "SIGN_IN_INSTEAD"
    assert fake.calls and fake.calls[0][0] == "fbGuest"
    assert "claim_legacy_account" in fake.db.calls[0][0]


def test_route_refuses_a_bad_old_token() -> None:
    client = build_client()
    fake = FakeClaimer(1)
    client.app.state.claimer = fake  # type: ignore[attr-defined]
    r = client.post("/v1/migrate/claim", json={"firebaseIdToken": token(aud="x")})
    assert r.status_code == 401 and fake.calls == []


class NoCertsClaimer(FakeClaimer):
    """Google's certificates out of reach (berry's link to googleapis down)."""

    def legacy_uid(self, firebase_token: str) -> str:
        def down() -> dict[str, str]:
            raise httpx.ConnectError("no route to googleapis")

        return firebase_uid(firebase_token, PROJECT, down)


def test_route_says_try_again_when_the_certificates_are_out_of_reach() -> None:
    # A 401 makes the app give up for good (#181), so an outage on our side must
    # not look like a refused token.
    client = build_client()
    fake = NoCertsClaimer(1)
    client.app.state.claimer = fake  # type: ignore[attr-defined]
    r = client.post("/v1/migrate/claim", json={"firebaseIdToken": token()})
    assert r.status_code == 503, r.text
    assert r.json()["error"]["code"] == "CLAIM_UNAVAILABLE"
    assert fake.calls == []


def test_a_key_google_added_within_the_hour_is_fetched_once(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    fetched: list[int] = []

    class Answer:
        def __init__(self, keys: dict[str, str]) -> None:
            self.keys = keys

        def raise_for_status(self) -> None:
            pass

        def json(self) -> dict[str, str]:
            return self.keys

    def get(url: str, timeout: float) -> Answer:
        fetched.append(1)
        return Answer({} if len(fetched) == 1 else CERTS)

    monkeypatch.setattr(httpx, "get", get)
    monkeypatch.setattr(claim_module, "_certs", {})
    assert firebase_uid(token(), PROJECT) == "fbGuest"
    assert len(fetched) == 2
    # Within the minute, an unknown key doesn't fetch again.
    with pytest.raises(jwt.InvalidTokenError):
        firebase_uid(token(kid="k9"), PROJECT)
    assert len(fetched) == 2


def test_route_is_absent_on_firebase() -> None:
    r = build_client().post("/v1/migrate/claim", json={"firebaseIdToken": token()})
    assert r.status_code == 404
