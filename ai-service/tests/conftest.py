"""Shared test fixtures for the AI service.

The whole suite runs against stubs with the SDK faked — no models, no live
Firebase, no network (docs/04-engineering/testing-strategy.md#ai-service).
"""

from collections.abc import Callable, Iterator

import pytest
from fastapi.testclient import TestClient

from app.config import Settings, get_settings
from app.main import create_app

# A plausible JPEG: SOI + APP0 marker + filler. The shell validates size/type,
# not decodability (that lands with the detector, F-008).
VALID_JPEG = b"\xff\xd8\xff\xe0" + b"0" * 64


@pytest.fixture
def make_client() -> Callable[..., TestClient]:
    """Factory: a TestClient whose settings are overridden per test.

    ``raise_server_exceptions=False`` so the catch-all 500 handler is exercised
    as a real client would see it, rather than re-raising into the test.
    """

    def _make(**settings_kwargs: object) -> TestClient:
        defaults: dict[str, object] = {
            "env": "dev",
            "auth_disabled": True,
            "stub_pipeline": True,
            "pipeline_version": "test-1",
            "active_breed": "breed-test",
        }
        defaults.update(settings_kwargs)
        app = create_app()
        app.dependency_overrides[get_settings] = lambda: Settings(**defaults)  # type: ignore[arg-type]
        return TestClient(app, raise_server_exceptions=False)

    return _make


@pytest.fixture
def client(make_client: Callable[..., TestClient]) -> TestClient:
    """The common case: auth disabled, stub pipeline on."""
    return make_client()


@pytest.fixture
def reset_admin_app() -> Iterator[None]:
    """Reset the admin layer's cached app so a faked SDK re-initialises."""
    from app.firebase import admin

    admin._app = None
    yield
    admin._app = None
