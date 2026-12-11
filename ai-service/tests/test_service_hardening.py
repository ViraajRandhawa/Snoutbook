"""Duet L25 and L35: auth on by default, no public API docs, app.* logs kept."""

from __future__ import annotations

import json
import logging

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app


def test_auth_is_on_unless_turned_off(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("AUTH_ENABLED", raising=False)
    assert Settings(_env_file=None).auth_enabled is True  # type: ignore[call-arg]


def test_with_auth_on_the_docs_and_schema_are_not_served() -> None:
    client = TestClient(create_app(Settings(auth_enabled=True)))
    bearer = {"Authorization": "Bearer x"}  # past the bearer precheck (C1)
    for path in ("/docs", "/redoc", "/openapi.json"):
        assert client.get(path, headers=bearer).status_code == 404, path
    assert client.get("/openapi.json").status_code == 401  # no token: refused unread


def test_with_auth_off_the_docs_are_there_for_local_work() -> None:
    client = TestClient(create_app(Settings(auth_enabled=False)))
    assert client.get("/openapi.json").status_code == 200


def test_info_from_the_app_modules_is_logged(capsys: pytest.CaptureFixture[str]) -> None:
    # The Supabase store, eraser, upkeep... log under app.*; that INFO was lost.
    create_app(Settings(env="prod"))
    logging.getLogger("app.admin.supa.store").info("kept", extra={"dogId": "d1"})
    line = capsys.readouterr().out.strip().splitlines()[-1]
    record = json.loads(line)
    assert record["message"] == "kept" and record["dogId"] == "d1"
    assert record["severity"] == "INFO"
