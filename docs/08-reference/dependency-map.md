# Dependency Map

> **Purpose:** Enumerates everything Snoutbook depends on outside this repository — services, artifacts, accounts — with failure impact and exit options.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Architecture Overview](../02-architecture/overview.md) · [Dependencies](../04-engineering/dependencies.md) · [Risks](../07-tracking/risks.md)

Package-level policy/rationale lives in [Dependencies](../04-engineering/dependencies.md); this map is the *system* view: what breaks when something outside our control fails, and what the exit costs.

## Dependency graph

```
                    ┌────────────── Snoutbook app (device) ──────────────┐
                    │                                                 │
              Firebase Auth ── Firestore ── Cloud Storage       AI service (Cloud Run)
                    │              │              │                   │
                    └── Google Play distribution  │             torch/faiss (baked in image)
                                                  │                   │
                                        model weights @ build ── HF Hub / torchvision (build-time only)
```

Build-time vs. run-time matters: model hubs are **build-time** dependencies (an outage delays deploys, never breaks production); Firebase and Cloud Run are **run-time** (outages break users).

## Run-time dependencies

| Dependency | Used for | If it fails | Exit cost |
|---|---|---|---|
| **Firebase Auth** | all identity | app unusable (no sign-in) | High — auth migration is the painful part of any Firebase exit ([ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md) accepted this) |
| **Firestore** | all data incl. embeddings | app unusable; AI service can't rebuild index | High (data export is easy; SDK coupling is the cost) |
| **Cloud Storage** | all images | profiles show placeholders; registration/indexing blocked | Medium (object copy-out is mechanical) |
| **Cloud Run** | AI service hosting | scans fail (`WARMING_UP`/timeouts); registration indexing queues up — app + profiles otherwise fine | **Low by design** — container runs anywhere; VM fallback documented in [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) |
| **Google Play** | distribution | can't ship updates; installed apps keep working | Low at pilot scale (APK side-loading is the India-pragmatic fallback for testers) |

**Deliberate blast-radius design:** the scan loop degrades independently of profiles — Firestore up + AI service down means "can't identify right now," never "the app is broken." The [error taxonomy](../04-engineering/errors-and-logging.md#app-error-taxonomy-dart) encodes each of these failures as a distinct designed experience.

## Build-time dependencies

| Dependency | Used for | If it fails |
|---|---|---|
| Hugging Face Hub / torchvision weight hosting | model weights at container build ([Model Registry](../03-ai/model-registry.md)) | deploys blocked until mirror found; **mitigation:** keep a local copy of active weights (cheap, do it at M2) |
| pub.dev / PyPI | packages | builds blocked; lockfiles + local caches make this a nuisance, not a crisis |
| Flutter SDK / Android toolchain | app builds | pinned channel; upgrades deliberate ([Dependencies policy 3](../04-engineering/dependencies.md#policy)) |

## Account/administrative dependencies (the boring SPOFs)

Google account owning Firebase + GCP projects · Google Play developer account ($25, needed by M5 — release-checklist prerequisite) · GitHub account/remote (backup + future CI) · **the solo developer** (bus factor 1 — the Dev OS itself is the standing mitigation, risk R-007).

## Review

Re-check this map at every milestone review; any new run-time dependency requires a row here *before* it ships (same rule as secrets — [Environments & Secrets](../04-engineering/environments-and-secrets.md#secrets-rules)).
