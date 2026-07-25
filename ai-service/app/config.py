"""Service configuration — the single home for every tunable.

Values are read from the environment (and an optional local ``.env``) with
dev-safe defaults, so the skeleton runs with zero configuration. Prod values
live in the Cloud Run service definition, not here
(docs/04-engineering/environments-and-secrets.md).

Every threshold, weight, and model id the pipeline reads lives here — inline
magic numbers are a lint smell (Coding Standards § both languages). The band /
gate / soft-weight defaults mirror docs/03-ai/confidence-and-matching.md and are
config so they change without a code deploy (F008-AC5, ADR-0010).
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

    # --- Pipeline mode --------------------------------------------------------
    # When true the routes return shaped fakes and NO torch/faiss import happens
    # (F007-T2). Default true so the repo's gates run torch-free; the Dockerfile /
    # Cloud Run revision sets STUB_PIPELINE=false to load real models. Setting it
    # false requires ACTIVE_* ids that resolve to real implementations.
    stub_pipeline: bool = True

    # --- Auth -----------------------------------------------------------------
    # When false (local/dev) the token dependency accepts any request and reports
    # a fixed dev uid. Cloud Run sets AUTH_ENABLED=true (Security § AI-service auth).
    auth_enabled: bool = False
    dev_uid: str = "dev-local-uid"

    # --- Firebase server-side identity (Admin SDK; F-007 onward) --------------
    firebase_project_id: str = "pawid-dev"
    firebase_storage_bucket: str = "pawid-dev.appspot.com"
    # Local dev only — absolute path to the dev service-account key JSON, kept
    # outside the repo. Absent on Cloud Run, which uses ambient identity.
    google_application_credentials: str = ""

    # --- Active model ids (Model Registry) ------------------------------------
    # "none" until the M2 bake-off picks winners (TD-003). Real mode requires ids
    # the registry factory recognises (docs/03-ai/model-registry.md).
    active_detector: str = "none"
    active_embedder: str = "none"
    active_breed: str = "none"

    # Bumped whenever any ACTIVE_* model changes (docs/02-architecture/api-spec.md).
    pipeline_version: str = "0.0.0-skeleton"

    # --- Quality gate (F-008; pipeline stage 1) -------------------------------
    # docs/03-ai/identification-pipeline.md#stage-1--detection--quality-gate.
    gate_min_dog_confidence: float = 0.5  # detector score below -> NO_DOG_DETECTED
    gate_min_bbox_area: float = 0.10  # bbox fraction of frame below -> too_small
    gate_min_sharpness: float = 0.15  # normalized Laplacian variance below -> too_blurry
    # Laplacian variance mapped to [0,1] by min(1, var / this). Full-scale value
    # at which the response's `sharpness` reads 1.0. Tunable on fixtures (F008-T3).
    #
    # Was 500.0, calibrated only against tests/conftest.py's white-noise fixture
    # (i.i.d. random pixels, Laplacian var ~50,000 -- ~100x any real photo,
    # since real content is spatially correlated). That let the gate ship
    # rejecting genuinely sharp real photos as "too_blurry" while the test
    # suite stayed green. Replaced with a value measured by running this exact
    # gate against a real photo pushed through the app's actual normalize
    # pipeline (1280px longest edge, JPEG q80): a sharp photo scored ~8-15,
    # a visibly blurred one ~2. Still a placeholder pending real field-v1 dog
    # photos (TD-003) -- but no longer wrong by two orders of magnitude.
    sharpness_var_full_scale: float = 20.0
    crop_pad_fraction: float = 0.10  # 10% pad around the detected bbox before crop

    # --- Breed heuristic (F-009; docs/03-ai/breed-classification.md) ----------
    breed_top_k: int = 3  # labels returned in the breed block
    breed_indie_mass_threshold: float = 0.30  # dingo/basenji-family mass -> indie
    breed_flat_top1_threshold: float = 0.35  # top-1 below this = flat dist -> indie
    breed_group_spread_min: int = 3  # top-3 spanning >= N breed groups -> indie/mix
    # At/above this top-1 confidence, trust the single breed and skip the
    # group-spread rule — a confident purebred must not be flagged indie by a
    # couple of tiny tail picks in other groups (protects F-009 AC2).
    breed_dominant_top1_threshold: float = 0.55

    # --- Search + matching (F-010) --------------------------------------------
    search_top_k: int = 20  # neighbors fetched before per-dog aggregation

    # --- Band policy + soft signals (docs/03-ai/confidence-and-matching.md) ---
    # ADR-0010: the service owns bands; the app renders them. Initial values are
    # placeholders until M3 calibration on scan data.
    band_high: float = 0.80
    band_mid: float = 0.60
    margin_min: float = 0.05
    # Soft re-rank weights. Bounded w_breed + w_geo <= 0.10 (normative); start at
    # 0 — the honest pure-embedding baseline until M3 proves each weight earns it.
    w_breed: float = 0.0
    w_geo: float = 0.0

    # --- Rate limiting (per-uid counter stub, F-007) --------------------------
    rate_limit_per_uid: int = 30  # requests per window; 0 disables

    @property
    def soft_weight_sum(self) -> float:
        """Sum of soft-signal weights — must stay <= 0.10 (normative bound)."""
        return self.w_breed + self.w_geo


@lru_cache
def get_settings() -> Settings:
    """Return the process-wide settings singleton (cached).

    Exposed as a FastAPI dependency so tests can override it via
    ``app.dependency_overrides`` without touching the environment.
    """
    return Settings()
