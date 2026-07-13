# Frontend Architecture

> **Purpose:** Defines how the Flutter app is structured — layers, state management, navigation, and folder layout — so every feature is built the same way.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Overview](overview.md) · [Screens](../01-product/screens.md) · [Coding Standards](../04-engineering/coding-standards.md) · [ADR-0003](decisions/ADR-0003-flutter.md)

The app is created in M0 via `flutter create` inside `app/` ([Repository Structure](../04-engineering/repository-structure.md)). This document is written before the code exists and is the blueprint the code must follow; if reality diverges, update this document deliberately.

## Layering

Three layers, dependencies point downward only:

```
Presentation   screens & widgets, no Firebase/HTTP imports
     │  watches state / calls methods
Application    controllers/notifiers (Riverpod), per-feature state machines
     │  calls
Data           repositories wrapping Firebase SDKs & the AI service client
```

- **Presentation** renders state and forwards intents. A widget importing `cloud_firestore` is a defect.
- **Application** holds feature state (e.g. the scan flow's `analyzing → result(band)` machine) and orchestrates repositories.
- **Data** is the only layer touching the network. Repositories expose domain types (`Dog`, `ScanResult`), never raw `DocumentSnapshot`s or HTTP responses. The AI service client speaks exactly the [API Specification](api-spec.md).

## State management

**Riverpod** — proposed in [ADR-0016](decisions/ADR-0016-riverpod-state-management.md) (status: Proposed; confirm during M0, tracked as Q-001):

- providers for repositories (constructor-injected, trivially fakeable in tests)
- `AsyncNotifier` per feature flow; UI consumes `AsyncValue` so loading/error states are impossible to forget — which [Screens](../01-product/screens.md) mandates anyway.

## Navigation

`go_router`, route-per-screen matching the S-## IDs in [Screens](../01-product/screens.md):

```
/            SPLASH-AUTH-GATE (redirect logic lives here)
/signin      /signin/create
/home
/scan        /scan/result
/register    (wizard steps as sub-state, one route — abandoning = leaving the route)
/dog/:dogId
/my-dogs     /history     /settings
```

Auth-gating is a router redirect on Firebase auth state — no per-screen checks.

## Folder plan (inside `app/lib/`)

Feature-first; shared code must earn its place in `core/`:

```
lib/
├── core/            theme, router, shared widgets, error mapping, formatters
├── data/            repositories + domain models (dog, scan, breed, user)
│   └── ai_client/   typed client for the AI service (mirrors api-spec.md)
└── features/
    ├── auth/        S-01..S-03
    ├── home/        S-04
    ├── scan/        S-05, S-06
    ├── register/    S-07a–d (wizard controller owns draft state)
    ├── dog_profile/ S-08
    ├── my_dogs/     S-09
    ├── history/     S-10
    └── settings/    S-11
```

Each feature folder contains `presentation/` (widgets/screens) and `application/` (controllers). Cross-feature imports go through `data/` or `core/` only — feature A never imports feature B.

## Camera & images

- Plugins: `camera` (viewfinder capture for scan + nose print), `image_picker` (gallery path), `flutter_image_compress`.
- Every image is resized/compressed on-device before any upload — longest edge 1280 px, JPEG q≈80, EXIF (including GPS) stripped. Rationale and numbers: [ADR-0014](decisions/ADR-0014-client-side-image-compression.md).
- Nose-print captures use the same pipeline with a tighter crop guide; quality feedback for registration photos comes from the service's [quality gate](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate) responses.

## Error & offline posture

- Repositories translate every failure into a small sealed set of app errors; UI copy per state is defined in [Errors & Logging](../04-engineering/errors-and-logging.md).
- V1 is online-first ([Known Limitations](../07-tracking/known-limitations.md)): Firestore's default offline cache is left enabled for reads (free resilience), but scanning and registration explicitly require connectivity and say so.

## Key packages of record

`firebase_core`, `firebase_auth`, `cloud_firestore`, `firebase_storage`, `flutter_riverpod`, `go_router`, `camera`, `image_picker`, `flutter_image_compress`, `http` (or `dio` — decide at F-011 implementation), `freezed`/`json_serializable` for models. Versions live only in `pubspec.yaml`; selection rationale in [Dependencies](../04-engineering/dependencies.md).

## Testing hooks

Repositories behind providers make widget tests cheap: override providers with fakes, no Firebase emulator needed for UI tests. What gets tested at which level: [Testing Strategy](../04-engineering/testing-strategy.md).
