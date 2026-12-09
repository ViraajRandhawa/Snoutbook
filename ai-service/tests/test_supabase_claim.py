"""POST /v1/migrate/claim and the Firebase ID token check behind it (ADR-0049)."""

from __future__ import annotations

import datetime as dt
from typing import Any

import jwt
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

from app.admin.supa.claim import firebase_uid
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


class FakeClaimer:
    def __init__(self, moved: int) -> None:
        self.moved = moved
        self.calls: list[tuple[str, str]] = []

    def legacy_uid(self, t: str) -> str:
        return firebase_uid(t, PROJECT, lambda: CERTS)

    def claim(self, legacy: str, new: str) -> int:
        self.calls.append((legacy, new))
        return self.moved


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


def test_route_refuses_a_bad_old_token() -> None:
    client = build_client()
    fake = FakeClaimer(1)
    client.app.state.claimer = fake  # type: ignore[attr-defined]
    r = client.post("/v1/migrate/claim", json={"firebaseIdToken": token(aud="x")})
    assert r.status_code == 401 and fake.calls == []


def test_route_is_absent_on_firebase() -> None:
    r = build_client().post("/v1/migrate/claim", json={"firebaseIdToken": token()})
    assert r.status_code == 404
