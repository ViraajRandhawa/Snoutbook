"""Shared test fixtures: a small in-memory JPEG and app/client builders."""

from __future__ import annotations

import os
from io import BytesIO

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

# The service defaults to auth on (L25); the suite runs as local dev does,
# and the tests that need auth turn it on themselves.
os.environ.setdefault("AUTH_ENABLED", "false")

from app.config import Settings, get_settings  # noqa: E402
from app.main import create_app  # noqa: E402


def make_jpeg(width: int = 200, height: int = 160, *, noisy: bool = True) -> bytes:
    """A valid JPEG. ``noisy`` -> high Laplacian variance (passes the blur gate)."""
    if noisy:
        rng = np.random.default_rng(7)
        array = rng.integers(0, 256, size=(height, width, 3), dtype=np.uint8)
        image = Image.fromarray(array)
    else:
        image = Image.new("RGB", (width, height), color=(120, 120, 120))
    buffer = BytesIO()
    image.save(buffer, format="JPEG", quality=92)
    return buffer.getvalue()


@pytest.fixture
def jpeg_bytes() -> bytes:
    return make_jpeg()


def build_client(settings: Settings | None = None) -> TestClient:
    """A TestClient whose request-time settings can be overridden (for auth tests)."""
    app = create_app()
    if settings is not None:
        app.dependency_overrides[get_settings] = lambda: settings
    return TestClient(app)


@pytest.fixture
def client() -> TestClient:
    return build_client()
