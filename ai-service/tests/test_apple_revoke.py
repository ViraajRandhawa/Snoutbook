"""POST /v1/account/apple-revoke (H11): code -> refresh token -> revoke, best effort."""

from __future__ import annotations

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient

from app.api.account import APPLE, AppleRevoker, get_apple_revoker
from app.main import create_app


def _key() -> tuple[str, ec.EllipticCurvePublicKey]:
    k = ec.generate_private_key(ec.SECP256R1())
    pem = k.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()
    return pem, k.public_key()


def _client(revoker: AppleRevoker | None) -> TestClient:
    app = create_app()
    app.dependency_overrides[get_apple_revoker] = lambda: revoker
    return TestClient(app)


def test_trades_the_code_and_revokes_the_refresh_token() -> None:
    pem, pub = _key()
    calls: list[tuple[str, dict[str, str]]] = []

    def handler(req: httpx.Request) -> httpx.Response:
        form = dict(httpx.QueryParams(req.content.decode()))
        calls.append((req.url.path, form))
        claims = jwt.decode(form["client_secret"], pub, algorithms=["ES256"], audience=APPLE)
        assert claims["iss"] == "TEAM" and claims["sub"] == "com.snoutbook.app"
        assert jwt.get_unverified_header(form["client_secret"])["kid"] == "KID"
        if req.url.path == "/auth/token":
            return httpx.Response(200, json={"refresh_token": "rt", "access_token": "at"})
        return httpx.Response(200)

    r = AppleRevoker(pem, "KID", "TEAM", "com.snoutbook.app", httpx.MockTransport(handler))
    res = _client(r).post("/v1/account/apple-revoke", json={"authorizationCode": "c1"})

    assert res.status_code == 200 and res.json() == {"revoked": True, "reason": "revoked"}
    assert [p for p, _ in calls] == ["/auth/token", "/auth/revoke"]
    assert calls[0][1]["code"] == "c1" and calls[0][1]["grant_type"] == "authorization_code"
    assert calls[1][1]["token"] == "rt" and calls[1][1]["token_type_hint"] == "refresh_token"


def test_a_refused_code_is_reported_not_raised() -> None:
    pem, _ = _key()
    t = httpx.MockTransport(lambda req: httpx.Response(400, json={"error": "invalid_grant"}))
    r = AppleRevoker(pem, "KID", "TEAM", "com.snoutbook.app", t)
    res = _client(r).post("/v1/account/apple-revoke", json={"authorizationCode": "old"})
    assert res.status_code == 200
    assert res.json() == {"revoked": False, "reason": "apple refused the code (invalid_grant)"}


def test_apple_unreachable_is_reported_not_raised() -> None:
    pem, _ = _key()

    def down(req: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("down", request=req)

    r = AppleRevoker(pem, "KID", "TEAM", "com.snoutbook.app", httpx.MockTransport(down))
    res = _client(r).post("/v1/account/apple-revoke", json={"authorizationCode": "c"})
    assert res.json() == {"revoked": False, "reason": "apple unreachable (ConnectError)"}


def test_without_a_key_it_says_so() -> None:
    res = _client(None).post("/v1/account/apple-revoke", json={"authorizationCode": "c"})
    assert res.status_code == 200 and res.json() == {"revoked": False, "reason": "not configured"}


def test_an_empty_code_is_rejected() -> None:
    res = _client(None).post("/v1/account/apple-revoke", json={"authorizationCode": ""})
    assert res.status_code in (400, 422)


def test_a_missing_key_file_counts_as_not_configured(tmp_path) -> None:
    from app.config import Settings

    s = Settings(
        apple_signin_key_file=str(tmp_path / "absent.p8"),
        apple_signin_key_id="KID",
        apple_signin_team_id="TEAM",
    )
    assert get_apple_revoker(s) is None
