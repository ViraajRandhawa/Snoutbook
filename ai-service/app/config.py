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
from typing import Literal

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
    # a fixed dev uid. On by default (Duet L25): a deploy that forgets the
    # variable must not answer as anyone. Local runs set AUTH_ENABLED=false
    # (.env.example); the tests do in conftest.py. The image sets it too.
    auth_enabled: bool = True
    # GET /v1/healthz shows its details (gallery size, queue, reads, model ids)
    # only with this in X-Health-Key when auth is on (security review M10).
    # Empty: nobody gets them. A secret: .env, never compose.
    health_detail_key: str = ""
    dev_uid: str = "dev-local-uid"

    # --- Firebase server-side identity (Admin SDK; F-007 onward) --------------
    firebase_project_id: str = "pawid-dev"
    firebase_storage_bucket: str = "pawid-dev.appspot.com"
    # Local dev only — absolute path to the dev service-account key JSON, kept
    # outside the repo. Absent on Cloud Run, which uses ambient identity.
    google_application_credentials: str = ""

    # --- Backend (ADR-0049) ----------------------------------------------------
    # firebase: Firestore, Firebase Auth, FCM (today's live beta).
    # supabase: Postgres, Supabase Auth and Storage, APNs, behind this switch
    # until cutover. Secrets are read from files, never from the environment:
    # the DB connection string (service role, session pooler) and the
    # service-role key, mounted beside firebase-sa.json on berry.
    backend: Literal["firebase", "supabase"] = "firebase"
    supabase_url: str = ""
    supabase_db_url_file: str = ""
    supabase_service_key_file: str = ""
    # The index follows change_log this often (seconds), in place of the
    # Firestore listeners (ADR-0032).
    supabase_poll_seconds: float = 5.0
    # APNs (token auth, .p8): iOS push without FCM. Empty key file = no iOS push.
    apns_key_file: str = ""
    apns_key_id: str = ""
    apns_team_id: str = ""
    apns_topic: str = "com.snoutbook.app"  # the iOS bundle id
    apns_sandbox: bool = False
    # Sign in with Apple token revoke on account deletion (H11, App Store
    # guideline 5.1.1(v)): a .p8 key with "Sign in with Apple" enabled for the
    # app id. Empty key file = revoke answers "not configured" and deletion
    # goes ahead (POST /v1/account/apple-revoke).
    apple_signin_key_file: str = ""
    apple_signin_key_id: str = ""
    apple_signin_team_id: str = ""
    apple_client_id: str = "com.snoutbook.app"  # the iOS bundle id: aud of its ID tokens

    # Upkeep emails on berry (report and signup alerts) through Resend, the
    # sender the privacy policy names. Key from a file; addresses are config.
    resend_key_file: str = ""
    mail_from: str = ""
    reports_to: str = ""
    signups_to: str = ""
    # The welcome email and the Android waitlist email (app.admin.supa.welcome).
    # Each off until the deploy says so. Ours stop for the day once all mail of the
    # UTC day, sign-up confirmations included, reaches welcome_per_day: the other 40
    # of Resend's free 100 are kept for confirmations.
    welcome_emails: bool = False
    waitlist_emails: bool = False
    # The Play closed-test invite: off until the test is open and its opt-in link,
    # https://play.google.com/apps/testing/com.snoutbook.app, is set here.
    play_invites: bool = False
    snoutbook_play_optin_url: str = ""
    welcome_per_hour: int = 30
    welcome_per_day: int = 60
    # Live deletes in the purge and draft jobs; off = log what they would do.
    upkeep_live: bool = False

    # --- Active model ids (Model Registry) ------------------------------------
    # "none" until the M2 bake-off picks winners (TD-003). Real mode requires ids
    # the registry factory recognises (docs/03-ai/model-registry.md).
    active_detector: str = "none"
    active_embedder: str = "none"
    active_breed: str = "none"
    # The explicit-photo filter (ADR-0052, app/pipeline/nsfw.py). Set in
    # deploy/berry/compose.yaml and deploy/modal/snoutbook_ai.py (ADR-0053).
    # "none" = photo uploads answer 503.
    active_nsfw: str = "none"
    # P(NSFW) from which a photo is held for review / refused (see nsfw.py).
    nsfw_hold_at: float = 0.25
    nsfw_reject_at: float = 0.85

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
    # The app mirrors the four gate values above in
    # app/lib/core/images/dog_vision.dart; tests/test_client_gate_mirror.py
    # fails when the two drift apart.

    # --- On-device detection (ADR-0025) -----------------------------------------
    # Kill switch: False makes every scan run the server detector again, whatever
    # the phone sent. Scans only; /v1/index always runs the server detector.
    trust_client_detection: bool = True
    # A phone's box is accepted only when the breed model, on the same forward
    # pass it makes anyway, puts at least this much of its full ImageNet softmax
    # on dog classes. Below it the scan falls back to the detector cascade, so a
    # wrong box costs time, never a wrong answer. Conservative until field data.
    client_box_min_dog_mass: float = 0.6

    # --- Breed heuristic (F-009; docs/03-ai/breed-classification.md) ----------
    breed_top_k: int = 3  # labels returned in the breed block
    breed_indie_mass_threshold: float = 0.30  # dingo/basenji-family mass -> indie
    breed_flat_top1_threshold: float = 0.35  # top-1 below this = flat dist -> indie
    breed_group_spread_min: int = 3  # top-3 spanning >= N breed groups -> indie/mix
    # At/above this top-1 confidence, trust the single breed and skip the
    # group-spread rule — a confident purebred must not be flagged indie by a
    # couple of tiny tail picks in other groups (protects F-009 AC2).
    breed_dominant_top1_threshold: float = 0.55
    # Photos POST /v1/breed will average over. Matches the registration wizard's
    # own cap (WizardState.maxBodyPhotos) — the endpoint exists to serve it, and
    # each extra photo is another full classifier pass on CPU.
    breed_max_photos: int = 5
    # Seconds a request body may take to arrive (app/body_limit.py, security
    # review C1). A 700 KB photo at 2G's ~30 KB/s takes about 25 s.
    body_deadline_seconds: float = 60.0

    # --- Search + matching (F-010) --------------------------------------------
    search_top_k: int = 20  # neighbors fetched before per-dog aggregation

    # Seconds before a scan re-reads the index from Firestore (BUG-010; 0 = never,
    # the pre-2026-07-28 behaviour). The FAISS index is process-local and Cloud
    # Run runs several instances, so a dog registered on instance A was invisible
    # to instances B..J until they happened to cold-start — presenting as *flaky
    # recognition*, the symptom most likely to be blamed on the embedder. This
    # bounds that staleness to a number instead of leaving it to chance.
    #
    # Firestore stays canonical (ADR-0007); this only makes "derived" mean
    # derived-recently rather than derived-once. The rebuild costs one
    # collection-group read of every active embedding, which is the same read
    # boot already does and TD-004 already accounts for.
    index_ttl_seconds: int = 120
    # ADR-0032: keep the copy in step with Firestore listeners instead of a full
    # read every TTL. On (berry), the full rebuild becomes a safety net every
    # ``index_listen_ttl_seconds``; a listener the client closed for good is
    # reopened at most every ``index_listen_retry_seconds``, with the short TTL
    # rebuild in charge meanwhile. Off (Modal: scales to zero, so a listener
    # would only add a full read per cold start), nothing changes.
    index_listen: bool = False
    index_listen_ttl_seconds: int = 21600
    index_listen_retry_seconds: int = 60

    # --- Sharing berry (ADR-0032) ---
    # AI_DRAIN: answer 503 to everything, healthz included, so the app goes to
    # the fallback while berry is being worked on.
    ai_drain: bool = False
    # Shedding: 503 SERVER_BUSY + Retry-After when berry's own work comes first.
    # Off by default (Modal never sheds). Values measured 2026-11 (ADR-0032).
    shed_enabled: bool = False
    shed_max_inflight: int = 1
    shed_max_queued: int = 1
    shed_load_with_viewers: float = 4.5  # someone streaming on Jellyfin (ADR-0034)
    # A backstop only (4 runnable a core): the CPU signal is shed_cpu_psi, our own
    # cgroup's CPU wait, since niced heavy-run work lifts the load without slowing us.
    shed_load: float = 16.0
    shed_cpu_psi: float = 40.0  # % of the last 10 s our threads waited for a CPU
    shed_mem_psi: float = 10.0  # % of the last 10 s our threads waited for memory (ADR-0055)
    shed_host_mem_psi: float = 40.0  # the whole host's: a backstop
    shed_retry_after_seconds: int = 60
    idle_gate_status_path: str = "/run/idle-gate/status.json"
    # Touched on each heavy request so the host's subfix pauses (berry only; "" = off).
    busy_marker_path: str = ""
    # Scan CPU (ADR-0034, berry only): threads per stage while nobody streams on
    # Jellyfin, and while someone does; breed and embed side by side when
    # nobody streams. 0 leaves torch's own count (Modal, Cloud Run).
    scan_threads: int = 0
    scan_threads_streaming: int = 2
    scan_parallel: bool = False
    viewers_cache_seconds: float = 15.0

    # --- Band policy + soft signals (docs/03-ai/confidence-and-matching.md) ---
    # ADR-0010: the service owns bands; the app renders them. ADR-0019 adds the
    # normalized route below. Values calibrated 2026-07-26 (model-registry.md).
    #
    # The absolute route. 0.80/0.60 were placeholders picked before any embedder
    # existed, and against a real dog they sat *above* every true cross-photo
    # match: two photos of one dog in different poses measured 0.66-0.76, so the
    # only thing that ever cleared 0.80 was a scan of the identical image — which
    # is exactly the reported "same photo matches, a new photo doesn't" symptom.
    # Re-measured on real same-dog pairs against a 100-dog impostor set
    # (docs/03-ai/model-registry.md): at 0.70, 0.5% of stranger pairs clear the
    # bar, comfortably inside the <=2% false-high goal, and every measured true
    # match clears it.
    band_high: float = 0.70
    band_mid: float = 0.55
    # Raised from 0.05: measured wrong answers had a median margin of 0.036, so a
    # 0.05 gap was well inside the noise of being confidently wrong. 0.12 is where
    # the joint criterion below lands at the 2% false-high bar.
    margin_min: float = 0.12

    # The normalized route (ADR-0019): how far the top dog stands above the median
    # *wrong* dog, as a fraction of the headroom above it. Scale-free, so these
    # survive an embedder swap that the absolute thresholds above would not.
    # Measured true matches separated at 0.55-0.66; wrong answers at a median of
    # 0.46 — genuinely overlapping distributions, which is why `high` requires
    # this *and* the absolute bar *and* the margin once a real field exists.
    band_high_sep: float = 0.55
    band_mid_sep: float = 0.35
    # Absolute similarity the normalized route may never crown below — the
    # interlock that stops "best of a uniformly terrible field" becoming a match.
    band_floor: float = 0.50
    # Fewer competitors than this and the impostor median is noise, so the
    # normalized route abstains and the absolute one decides alone. Relevant right
    # now: a gallery this small is exactly today's reality.
    band_min_impostors: int = 3

    # The breed gate (ADR-0035). A candidate leaves the result when the scan and
    # the dog are both confident pure breeds whose top-3 lists barely overlap
    # (sum of min(p_scan, p_dog) over shared labels). Measured on dev2
    # 2026-11-21: the same dog overlaps 0.56-0.95, a Labrador scan against the
    # beagles 0.006-0.18. Cosine cannot do this alone: the beagles reached 0.64
    # against Simba's photos while Simba's weakest own photo scored 0.56.
    # BREED_GATE=off turns it off with a recreate, no rebuild.
    breed_gate: bool = True
    breed_gate_min_confidence: float = 0.60  # top-1 on both sides, or no gate
    breed_gate_max_overlap: float = 0.25  # below this, the breeds disagree
    # Above the measured impostor max (0.80, docs/03-ai/model-registry.md): a
    # near-identical photo beats a breed-model disagreement.
    breed_gate_cosine_override: float = 0.80
    # Rows under this cosine are not shown on any band (ADR-0035, superseding
    # ADR-0020's "low shows its closest dog"). Nothing left means "No match".
    show_floor: float = 0.55
    # Two dogs with photos at least this close are one dog registered twice:
    # one row, the better one. Different photos of one dog measured <= 0.87.
    duplicate_photo_cosine: float = 0.97

    # Soft re-rank weights. Bounded w_breed + w_geo <= 0.10 (normative). w_geo is
    # non-zero as of 2026-07-26 (decision-log): coarse location is the signal that
    # splits visually similar dogs across neighbourhoods, and at 0.06 it can move
    # a candidate one rung, never manufacture a match (ADR-0008).
    #
    # w_breed is non-zero as of 2026-07-28, at the 0.04 the bound leaves. It is
    # the *second* independent axis after geography: two dogs that share a
    # neighbourhood and an embedding neighbourhood can still be a Labrador and an
    # Indie, and breed is the only signal in the pipeline that says so. It is
    # deliberately the smaller of the two weights — breed estimates are weakest
    # on exactly the dogs this product is for (docs/03-ai/breed-classification.md
    # § the Indie problem), so it gets the vote that breaks ties, not one that
    # decides them. **Not yet validated on field data**: like the bands before
    # 2026-07-26, this number is reasoned rather than measured, and the field-v1
    # bake-off is what turns it into a real one (TD-003). The bound is what makes
    # shipping it safe meanwhile — see test_ranking.py's soft-signal tests, which
    # pin that no weight combination can promote a dog past the `high` bar.
    w_breed: float = 0.04
    w_geo: float = 0.06
    # Distance under which two geohash-5 cells count as neighbouring (~one cell).
    geo_near_km: float = 6.0

    # Area + breed first (ADR-0029). A dog in the scan's area and of a compatible
    # breed whose raw cosine is at least `prior_floor` is ordered ahead of dogs
    # from elsewhere unless one of them leads it by more than `w_prior`. Below the
    # floor the whole index decides (a dog seen far from home is still found).
    # Ordering only, like w_breed/w_geo: bands read the raw cosine (BUG-012/013),
    # so it cannot create a `high`. Dev-data eval 2026-11-20 (scripts/scan_eval.py,
    # ADR-0029): every w_prior from 0.04 to 0.12 scored the same at floor 0.50, and
    # floor 0.40 won one extra re-scan out of three; the smallest weight that
    # takes the floor-0.40 gain is 0.06, kept with the safer 0.50 floor until
    # field data says otherwise.
    w_prior: float = 0.06
    prior_floor: float = 0.50
    # Extra neighbours fetched from inside the prior set, so a nearby dog of the
    # right breed is considered even when it is outside the global top-k.
    prior_top_k: int = 20

    # --- Rate limiting (per-uid counter stub, F-007) --------------------------
    # Per uid and minute (app/deps.py RateLimiter): every call, then photo and
    # scan work, which may come 30 at once (a dog's photos) and 15 a minute after.
    rate_limit_per_uid: int = 60  # 0 disables
    rate_limit_heavy_burst: int = 30
    rate_limit_heavy_per_minute: int = 15
    # Scans of one account in 24 hours, berry's and Modal's together: the receipts they
    # left (Board.scans_today). A scan that offers nothing to confirm (no dog in the photo,
    # or an old app's scan without a likely dog) leaves none and isn't counted. 0 disables.
    scans_per_day: int = 300

    # --- Photos of a registered dog (sb26) -------------------------------------
    # An owner can't remove a photo below this many gallery photos: the number
    # registration needs (kMinDogPhotos in the app, camera_shot.dart).
    min_dog_photos: int = 2

    # --- Scan confirmations (ADR-0036) ----------------------------------------
    # A scan with candidates writes a receipt (scanReceipts/{scanId}) and returns
    # the service's own crop, so the app can ask "Is this <dog>?". A receipt
    # write slower than this is abandoned and the scan answers without asking.
    receipt_timeout_seconds: float = 1.5
    receipt_ttl_hours: int = 24

    # --- Picks (ADR-0038) ---
    # Most dogs (a count, not metres: the 100 m circle of ADR-0048 does not
    # touch it; reviewed in round 8) of the 9-cell area a pick=1 scan returns
    # and lets the person pick.
    # Over it, the scan's own cell comes first and the rest is cut at random.
    area_cap: int = 200
    # A pick=2 scan (ADR-0044) is not cut at random: the app ranks the area by
    # distance itself, so every dog it may show has to be in the receipt. This
    # only keeps one receipt well under Firestore's 1 MiB in a crowded city.
    area_pick_cap: int = 3000
    # Push notifications (ADR-0044): FCM HTTP v1 with the Firebase service
    # account. Off sends nothing; the app's switches stay as they are.
    push_enabled: bool = True
    confirmation_crop_long_side: int = 512
    confirmation_crop_max_bytes: int = 140_000
    # LEARN_CONFIRMATIONS=off: no learned photo is loaded or embedded; matching
    # runs on registrations alone. Receipts and the question stay on.
    learn_confirmations: bool = True
    # Newest N approved "yes" crops per dog go into the gallery.
    learned_per_dog: int = 20
    # A crop this close to one of the dog's photos adds nothing: skipped.
    learned_duplicate_cosine: float = 0.97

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
