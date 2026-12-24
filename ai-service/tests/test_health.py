"""Trivial contract test for GET /v1/healthz — proves the skeleton serves and
that the JSON shape matches api-spec.md (camelCase keys, modelIds triplet)."""

from fastapi.testclient import TestClient

from app.config import Settings, get_settings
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

    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(pipeline_version="test-xyz")
    client = TestClient(app)

    body = client.get("/v1/healthz").json()

    assert body["pipelineVersion"] == "test-xyz"


def _app(settings: Settings) -> TestClient:
    # The open paths skip the bearer check, so healthz needs no token here.
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: settings
    return TestClient(app)


def test_with_auth_on_anyone_gets_only_the_status() -> None:
    # Security review M10: no gallery size, queue or model ids without the key.
    client = _app(Settings(auth_enabled=True, health_detail_key="k" * 32))

    assert client.get("/v1/healthz").json() == {"status": "ok"}
    assert client.get("/v1/healthz", headers={"X-Health-Key": "wrong"}).json() == {"status": "ok"}
    body = client.get("/v1/healthz", headers={"X-Health-Key": "k" * 32}).json()
    assert body["indexSize"] == 0 and set(body["modelIds"]) == {"detector", "embedder", "breed"}
    assert "load" in body


def test_with_auth_on_and_no_key_nobody_gets_details() -> None:
    client = _app(Settings(auth_enabled=True))
    assert client.get("/v1/healthz", headers={"X-Health-Key": ""}).json() == {"status": "ok"}


def test_busy_is_still_a_503_without_the_key() -> None:
    # The app's failover and the berry watch read the 503; that stays public.
    from app.load_guard import LoadGuard

    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(auth_enabled=True)
    app.state.load_guard = LoadGuard(
        Settings(shed_enabled=True),
        load=lambda: 20.0,
        mem_psi=lambda: 0.0,
        host_mem_psi=lambda: 0.0,
        viewers=lambda: 0,
    )
    r = TestClient(app).get("/v1/healthz")
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "SERVER_BUSY"


def test_healthz_runs_on_the_event_loop_not_the_threadpool() -> None:
    # Duet M19: a full threadpool (sync routes, H17) must not delay the 1.5 s
    # health check the app's failover waits for.
    import inspect

    from app.api.health import healthz

    assert inspect.iscoroutinefunction(healthz)
