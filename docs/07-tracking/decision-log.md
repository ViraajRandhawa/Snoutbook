# Decision Log

> **Purpose:** Chronological, one-line record of every decision made on the project — significant ones link to their ADR; small ones live here entirely.
> **Class:** Living (append-only in spirit; rows are never rewritten, only followed by newer rows) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [ADR Index](../02-architecture/decisions/README.md) · [Session Workflow](../00-meta/session-workflow.md)

Add a row the moment a decision is made (session-end step 4 verifies). Newest rows at the top. A "decision" is anything a future session might otherwise re-argue.

| Date | Decision | Depth |
|---|---|---|
| 2026-07-14 | Built a **beta vertical-slice demo** (welcome → register dog → community list → scan → mock match) that jumps ahead of the M1/M2/M3 sequence to produce a showable build. This is demo/prototype code, not the milestone features — those will formalize/replace it. Owner-approved (session objective) | [devlog 2026-07-14-001](devlog/2026-07-14-001-beta-vertical-slice.md) |
| 2026-07-14 | Beta backend brought live on `pawid-app-dev`: Firestore DB (`asia-south1`) + rules/indexes deployed; **demo auth + open create rule** stand in for real Firebase Auth (Identity Platform init is console-gated) | [TD-BETA-AUTH](tech-debt.md) |
| 2026-07-14 | Beta shortcuts, all logged as debt: inline base64 photos (not Storage), client-side **mock recognition** (no real AI, labelled in UI), dev-only Firebase wiring (no flavors) | [tech-debt.md](tech-debt.md) |
| 2026-07-14 | Firebase Flutter deps pinned to the **2024 stable generation** (core 3.x / auth 5.x / firestore 5.x / storage 12.x) — the 6.x/13.x line is a broken combo (`FirebasePlugin` missing from core_platform_interface 7.x) | [TD-BETA-DEPS](tech-debt.md) |
| 2026-07-13 | Firebase project IDs are **`pawid-app-dev`** / **`pawid-app-prod`** (not `pawid-dev`/`pawid-prod` — the bare IDs are taken globally; IDs are immutable). Display names stay "PawID Dev"/"PawID Prod". Both created 2026-07-13; region set at first resource (Firestore/Storage) = `asia-south1`. Private GitHub remote `ViraajRandhawa/PawID` created + first push (main seeded, feature branch PR'd) — clears R-007 | [Environments & Secrets](../04-engineering/environments-and-secrets.md#environments) |
| 2026-07-13 | Env switch (F001-T2): a single `--dart-define=ENV` selects the environment; unknown/empty ENV **fails safe to `dev`, never `prod`** (unrecognised builds hit the disposable project). `AI_BASE_URL` is a per-device dart-define with no default (varies by how the device reaches the dev box). Env config lives in `app/lib/core/env/` behind `envConfigProvider` | [F-001](../05-planning/features/F-001-project-scaffolding.md) |
| 2026-07-13 | Riverpod **confirmed** as state management (ADR-0016 Proposed→Accepted) — F001-T3 evidence: `go_router` auth gate + `AsyncNotifier` + 3 Firebase-free provider-override tests, all green. Q-001 closed | [ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md) |
| 2026-07-13 | Dev/test platform: **iOS-first**, run on a physical iPhone via Mac builds; code + gates stay on Windows; Android now secondary in the dev loop. Amends ADR-0003 workflow; release/market sequencing → Q-007 | [ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md) |
| 2026-07-13 | Initial confidence thresholds set as placeholders (high ≥ 0.80 + margin ≥ 0.05; mid ≥ 0.60) pending M3 calibration | [Confidence & Matching](../03-ai/confidence-and-matching.md#band-policy) |
| 2026-07-13 | Breed knowledge V1 coverage: ~30 entries, Indie-first list | [Breed Knowledge Base](../03-ai/breed-knowledge-base.md#v1-coverage) |
| 2026-07-13 | Image policy constants: 1280 px longest edge, JPEG q≈80, 4 MB hard cap, EXIF stripped | [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md) |
| 2026-07-13 | Firebase/Cloud Run region: `asia-south1` (Mumbai) | [Overview § Environments](../02-architecture/overview.md#environments) |
| 2026-07-13 | Riverpod proposed for state management; decide during M0 | [ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md) (Proposed), Q-001 |
| 2026-07-13 | Versioning scheme: app semver, API /v1, model registry IDs, milestone tags | [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md) |
| 2026-07-13 | Images normalized client-side (resize/compress/EXIF-strip) | [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md) |
| 2026-07-13 | AI service hosted on Cloud Run, CPU, scale-to-zero; VM documented as fallback | [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) |
| 2026-07-13 | Dog profiles public-read; humans minimally exposed; coarse-only location | [ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md) |
| 2026-07-13 | Breed knowledge = curated static content in Firestore; RAG deferred | [ADR-0011](../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) |
| 2026-07-13 | Scan UX driven by three server-computed confidence bands | [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md) |
| 2026-07-13 | Nose prints captured & stored in V1; matching deferred to research track | [ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md) |
| 2026-07-13 | Breed/location assist ranking as soft signals only (inverts original hard-filter sketch) | [ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md) |
| 2026-07-13 | Firestore canonical for embeddings; FAISS rebuilt in-memory at boot | [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) |
| 2026-07-13 | V1 uses pretrained models only; no training/fine-tuning | [ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md) |
| 2026-07-13 | All CV runs in a standalone FastAPI service behind /v1 | [ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md) |
| 2026-07-13 | Firebase (Auth/Firestore/Storage) is the whole backend; no Functions in V1 | [ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md) |
| 2026-07-13 | Flutter for the mobile app; Android-first release | [ADR-0003](../02-architecture/decisions/ADR-0003-flutter.md) |
| 2026-07-13 | Monorepo: app/ + ai-service/ + docs/ + tools/ | [ADR-0002](../02-architecture/decisions/ADR-0002-monorepo.md) |
| 2026-07-13 | Entire Dev OS (docs + planning + tracking) lives in-repo as Markdown | [ADR-0001](../02-architecture/decisions/ADR-0001-docs-as-code-development-os.md) |
| 2026-07-13 | Product working name: **PawID**; V1 region focus: **India**; team model: solo + AI sessions | this log (user decisions at Dev OS inception) |
