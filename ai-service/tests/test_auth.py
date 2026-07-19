"""F007-T1 — the auth dependency: token in, uid out, or UNAUTHENTICATED.

A tiny app with one route exercising ``RequireUid`` lets these assert the
dependency's behaviour directly, independent of any real endpoint."""


import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.auth import RequireUid
from app.config import Settings, get_settings
from app.errors import register_error_handlers


def _whoami_app(**settings_kwargs: object) -> FastAPI:
    app = FastAPI()
    register_error_handlers(app)
    app.dependency_overrides[get_settings] = lambda: Settings(**settings_kwargs)  # type: ignore[arg-type]

    @app.get("/whoami")
    def whoami(uid: RequireUid) -> dict[str, str]:
        return {"uid": uid}

    return app


def test_missing_header_is_unauthenticated() -> None:
    client = TestClient(_whoami_app(env="dev", auth_disabled=False))
    resp = client.get("/whoami")
    assert resp.status_code == 401
    assert resp.json()["error"]["code"] == "UNAUTHENTICATED"


def test_non_bearer_header_is_unauthenticated() -> None:
    client = TestClient(_whoami_app(env="dev", auth_disabled=False))
    resp = client.get("/whoami", headers={"Authorization": "Basic abc123"})
    assert resp.status_code == 401


def test_empty_bearer_token_is_unauthenticated() -> None:
    client = TestClient(_whoami_app(env="dev", auth_disabled=False))
    resp = client.get("/whoami", headers={"Authorization": "Bearer   "})
    assert resp.status_code == 401


def test_valid_token_returns_uid(monkeypatch: pytest.MonkeyPatch) -> None:
    # Fake the verifier so the full bearer path runs without the real SDK.
    from app.firebase import admin

    monkeypatch.setattr(admin, "verify_id_token", lambda token: "uid-123")
    client = TestClient(_whoami_app(env="dev", auth_disabled=False))
    resp = client.get("/whoami", headers={"Authorization": "Bearer good.token.here"})
    assert resp.status_code == 200
    assert resp.json() == {"uid": "uid-123"}


def test_rejected_token_is_unauthenticated(monkeypatch: pytest.MonkeyPatch) -> None:
    from app.firebase import admin

    def _boom(token: str) -> str:
        raise ValueError("bad signature")

    monkeypatch.setattr(admin, "verify_id_token", _boom)
    client = TestClient(_whoami_app(env="dev", auth_disabled=False))
    resp = client.get("/whoami", headers={"Authorization": "Bearer bad.token"})
    assert resp.status_code == 401
    assert resp.json()["error"]["code"] == "UNAUTHENTICATED"


def test_auth_disabled_attributes_dev_uid() -> None:
    client = TestClient(_whoami_app(env="dev", auth_disabled=True, dev_uid="local-dev"))
    resp = client.get("/whoami")
    assert resp.status_code == 200
    assert resp.json() == {"uid": "local-dev"}


def test_auth_disabled_is_ignored_in_prod() -> None:
    # The escape hatch must not open the door in prod: no token ⇒ 401.
    client = TestClient(_whoami_app(env="prod", auth_disabled=True))
    resp = client.get("/whoami")
    assert resp.status_code == 401
    assert resp.json()["error"]["code"] == "UNAUTHENTICATED"
