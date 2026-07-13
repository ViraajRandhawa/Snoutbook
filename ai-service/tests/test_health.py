"""Trivial contract test for GET /v1/healthz — proves the skeleton serves and
that the JSON shape matches api-spec.md (camelCase keys, modelIds triplet)."""

from fastapi.testclient import TestClient

from app.main import create_app


def test_healthz_returns_ok_with_contract_shape() -> None:
    client = TestClient(create_app())

    response = client.get("/v1/healthz")

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert body["indexSize"] == 0
    assert "pipelineVersion" in body
    assert set(body["modelIds"]) == {"detector", "embedder", "breed"}


def test_settings_override_is_reflected() -> None:
    # Proves the config dependency is a real test seam: overriding it changes
    # the reported identity without any environment mutation.
    from app.config import Settings, get_settings

    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(pipeline_version="test-xyz")
    client = TestClient(app)

    body = client.get("/v1/healthz").json()

    assert body["pipelineVersion"] == "test-xyz"
