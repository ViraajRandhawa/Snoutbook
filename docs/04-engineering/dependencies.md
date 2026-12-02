# Dependencies

> **Purpose:** The dependency policy — how third-party packages and model weights are chosen, licensed, pinned, and retired — plus the rationale table for load-bearing choices.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Coding Standards](coding-standards.md) · [Model Registry](../03-ai/model-registry.md) · [Dependency Map](../08-reference/dependency-map.md)

**Versions live only in `pubspec.yaml` / `requirements.txt`** — never duplicated here (they'd rot). This document holds policy and *why*, the [Dependency Map](../08-reference/dependency-map.md) holds system-level failure analysis.

## Policy

1. **A dependency must beat writing it ourselves by a clear margin.** Left-pad-sized utilities get written, not installed.
2. **Adoption checklist** (before first import): license passes the rules below → maintenance pulse (recent releases, issue triage) → row added to the table below with one-line rationale → pinned.
3. **Pinning:** Python `requirements.txt` exact-pins (`==`); Flutter `pubspec.yaml` caret constraints + committed `pubspec.lock`. Upgrades are deliberate acts (chore commits), reviewed against changelogs — never drive-by.
4. **Model weights are dependencies too:** exact revision (HF commit hash / torchvision version) recorded in the [Model Registry](../03-ai/model-registry.md); pulled at container build, never committed ([Repository Structure rule 3](repository-structure.md#rules)).

## License rules

| License | Verdict |
|---|---|
| MIT / BSD / Apache-2.0 | ✅ default yes |
| MPL / LGPL (dynamically linked) | ⚠️ case-by-case, decision-log line |
| **AGPL / SSPL** | ❌ **never** — network-service copyleft would obligate releasing the service source. Concretely: **YOLOv5/YOLOv8 (Ultralytics) are banned** despite being the reflexive detector choice; torchvision detectors are the sanctioned path (risk R-005) |
| Model weights with research-only / non-commercial terms | ❌ for anything shipped; ⚠️ allowed in offline bake-off evaluation only, clearly marked in the registry |

## Load-bearing dependencies & rationale

### Flutter app

| Package | Why this one |
|---|---|
| `firebase_core/auth/cloud_firestore/firebase_storage` | First-party FlutterFire — the [ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md) bet made concrete |
| `flutter_riverpod` | [ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md) (Proposed) — DI + state + test seams |
| `go_router` | Declarative routing + auth redirects; Flutter-team maintained |
| `camera` | Viewfinder control needed for scan + nose macro (image_picker alone can't). Also supplies the frame stream the scan reticle's stillness auto-capture reads ([TD-BETA-NOSE](../07-tracking/tech-debt.md)) |
| `image_picker` | Gallery path |
| `google_fonts` | Rounded type (Quicksand/Nunito) for the cozy identity; Apache-2.0, Material-maintained. **Trade-off accepted:** fonts are fetched once at first launch and cached, so a cold offline start falls back to the system font — degraded, never broken. Bundling the `.ttf`s instead is the fix if that ever matters |
| `path_provider` | The app's cache folder, for the "note seen" mark that must not survive a restored backup (`pick_note_seen.dart`); BSD-3-Clause, Flutter team, already a transitive dep of `google_fonts` |
| `flutter_image_compress` | Native-speed resize/JPEG for [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md); EXIF drop verified in F-004 tests |
| `freezed` + `json_serializable` | Immutable models without hand-written boilerplate ([Coding Standards](coding-standards.md#dart--flutter-app)) |
| `http` | F-011's AI client — multipart `POST /v1/analyze`. Dart-team maintained, MIT; was already resolving transitively via the Firebase plugins, promoted to a direct dependency once the app started calling it itself (2026-07-23) |
| `geolocator` | The coarse-location signal ([ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md), added 2026-07-26). MIT, Baseflow-maintained, the de-facto Flutter geolocation plugin. **Only ever called at `LocationAccuracy.low`** and the reading is reduced to a geohash-5 cell before anything is stored or sent — the plugin can return a precise fix, and the app deliberately declines to keep one (`core/location/geohash.dart`, Android manifest requests `ACCESS_COARSE_LOCATION` only). Every failure path (permission denied, services off, timeout) returns null and the feature simply sits out; nothing it does can block a registration or a scan |
| `url_launcher` | Opens the privacy policy and terms (in-app browser) and the Grievance Officer's email from Settings and the age step (Apple 5.1.1(i), IT Rules 2021; added 2026-11-16). BSD-3-Clause, maintained by the Flutter team. Tests replace it through `linkOpenerProvider` (`core/legal/legal_links.dart`). The Android manifest declares `https` and `mailto` queries |

### AI service

| Package | Why this one |
|---|---|
| `fastapi` + `uvicorn` | The service framework ([ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md)); Pydantic schemas double as the executable API spec |
| `torch` + `torchvision` (CPU wheels) | Model runtime; torchvision also supplies the sanctioned detector family |
| `timm` | Backbone zoo for classifier/embedder candidates |
| `faiss-cpu` | [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) |
| `firebase-admin` | Token verify + Firestore/Storage server access |
| `Pillow` | Image decode/EXIF handling server-side backstop |
| `ruff`, `mypy`, `pytest` | Toolchain ([Coding Standards](coding-standards.md#python-ai-service)) |

**CPU-wheel note:** `torch` installs from the CPU index (`--index-url https://download.pytorch.org/whl/cpu`) — keeps the container GB-smaller and matches [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md).

## Removal

A dependency that stops earning its row gets removed in a dedicated chore commit; its row moves to a "retired" line with the reason (rot, replacement, security). Unused imports lingering "just in case" are debt — file TD rows honestly.
