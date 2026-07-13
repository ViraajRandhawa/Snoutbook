"""Service configuration — the single home for every tunable.

Values are read from the environment (and an optional local ``.env``) with
dev-safe defaults, so the skeleton runs with zero configuration. Prod values
live in the Cloud Run service definition, not here
(docs/04-engineering/environments-and-secrets.md).

Only the config the service actually reads today lives here. Band/weight/gate
tunables are documented in ``.env.example`` and wired when the M2 pipeline that
consumes them lands — adding dead fields now would be the gold-plating the M0
walking-skeleton rule forbids.
"""

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Environment-overridable service settings.

    Field names map to upper-cased env vars (``env`` -> ``ENV``,
    ``active_embedder`` -> ``ACTIVE_EMBEDDER``, ...).
    """

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    # Environment: gates log verbosity (dev | prod).
    env: str = "dev"

    # Firebase server-side identity (used from F001-T4 / F-007 onward).
    firebase_project_id: str = "pawid-dev"
    # Local dev only — absolute path to the dev service-account key JSON, kept
    # outside the repo. Absent on Cloud Run, which uses ambient identity.
    google_application_credentials: str = ""

    # Active model ids (Model Registry). Placeholders until the M2 bake-off
    # picks winners — tracked as TD-003.
    active_detector: str = "none"
    active_embedder: str = "none"
    active_breed: str = "none"

    # Bumped whenever any ACTIVE_* model changes (docs/02-architecture/api-spec.md).
    pipeline_version: str = "0.0.0-skeleton"


@lru_cache
def get_settings() -> Settings:
    """Return the process-wide settings singleton (cached).

    Exposed as a FastAPI dependency so tests can override it via
    ``app.dependency_overrides`` without touching the environment.
    """
    return Settings()
