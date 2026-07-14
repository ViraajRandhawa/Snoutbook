# Devlog 2026-07-14-001: Beta vertical-slice demo (register → community → mock scan)

> **Purpose:** Records development session 001 of 2026-07-14.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-001](../../05-planning/features/F-001-project-scaffolding.md) · [tech-debt](../tech-debt.md) · [M0](../../05-planning/milestones/M0-foundation.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-14 |
| **Session objective** | Produce a showable beta build: finish the Firebase wiring, then build a full vertical slice (register a dog → community list → scan → match) on top, iOS-ready |
| **Time spent** | ~1 long AI-assisted session |
| **Overall project progress** | M0 all-but-complete; a beta demo built ahead of the milestone sequence. 0 / 6 milestones formally complete |
| **Confidence level** | High in the build (analyze + tests + web build all green; Firestore round-trip verified live) · explicit that the AI/auth/photo paths are labelled beta shortcuts, not the real thing |

## Tasks completed

- **F001-T2 (partial)** — `flutterfire configure` against `pawid-app-dev` for ios+android+web → `lib/firebase_options.dart`; real `FirebaseAuthRepository` written. Prod project + build flavors deferred ([TD-BETA-FLAVORS](../tech-debt.md)).
- **F001-T4 (done)** — real Firestore round-trip against `pawid-app-dev`: DB created (`asia-south1`), rules + composite index deployed, 3 seed dogs written, app reads/writes the `dogs` collection. Caveat: demo auth, not authenticated ([TD-BETA-AUTH](../tech-debt.md)).
- **Beta vertical slice built** (ahead of M1/M2/M3, owner-approved): welcome/anonymous-style sign-in → home hub → **register** (photo + name/sex/age/ear-notch/area/notes → Firestore) → **community list** (live `StreamProvider`) → **dog profile** → **scan** (capture → `analyzing` → result) with a **labelled mock** recognition.

## Features progressed

- **F-001 Project scaffolding:** T1/T3/T5 → **T1, T3, T4, T5 done; T2 partial; T6 partial**.
- Net-new (demo code, not yet a formal feature): `data/dogs`, `data/scan`, `data/ai_client` (mock), and `features/{register,my_dogs,dog_profile,scan}` + a themed `home`.

## Architecture changes

- App gained the data/application/presentation layering for dogs + scan following [frontend.md](../../02-architecture/frontend.md): `DogRepository` (interface + `FirestoreDogRepository` + fake, mirroring `AuthRepository`), `RegisterController`/`ScanController` `AsyncNotifier`s, screens consuming `AsyncValue`.
- `MockRecognitionService` sits in `data/ai_client/` — the exact seam the real AI client (F-011) will replace.
- No canonical architecture doc changed; the beta *subsets and diverges from* [data-model.md](../../02-architecture/data-model.md) (documented as debt, not a schema change).

## Files modified

- **New app code:** `lib/data/dogs/{dog,dog_repository}.dart`; `lib/data/scan/scan_result.dart`; `lib/data/ai_client/mock_recognition_service.dart`; `lib/data/auth/firebase_auth_repository.dart`; `lib/features/register/…`, `lib/features/my_dogs/…`, `lib/features/dog_profile/…`, `lib/features/scan/…`; `lib/core/{images/image_capture,widgets/dog_photo,theme/app_theme}.dart`. Rewrote `main.dart`, `home_screen.dart`, `sign_in_screen.dart`, `app_router.dart`, `widget_test.dart`; regenerated `firebase_options.dart`. `pubspec.yaml` (+firebase, image_picker; pinned generation).
- **Native config:** `ios/Runner/Info.plist` (camera + photo-library usage strings); `android/app/build.gradle.kts` (minSdk 23); web platform added.
- **Backend:** `firebase.json`, `firestore.rules`, `firestore.indexes.json` (deployed to `pawid-app-dev`).
- **Docs:** tech-debt (TD-BETA-*), decision-log, F-001, dashboard, this devlog + index.

## Problems encountered → solutions

- **`FirebasePlugin` not found at compile time.** → The latest FlutterFire (core 4.x / auth 6.x / firestore 6.x) resolves `firebase_core_platform_interface 7.x`, which dropped the `FirebasePlugin` base class those plugins still import — a broken published combo. Pinned to the 2024 stable generation (core 3.x / auth 5.x / firestore 5.x / storage 12.x); analyze + tests + web build then green. ([TD-BETA-DEPS](../tech-debt.md))
- **Anonymous auth couldn't be enabled headlessly.** → Admin API returns `CONFIGURATION_NOT_FOUND` (Firebase Auth never initialized on the project); enabling Identity Platform is `PERMISSION_DENIED` (org/terms gate); browser extension not connected. Owner chose demo auth + open dev create rule over doing the console click. ([TD-BETA-AUTH](../tech-debt.md))
- **Cloud Storage provisioning risk** (Blaze/billing on new projects). → Sidestepped entirely: photos stored inline as downscaled base64 in the Firestore doc for the beta. ([TD-BETA-PHOTO](../tech-debt.md))
- **`flutter build web` no-op'd** ("not configured for the web"). → The app was `flutter create`'d iOS+Android only; ran `flutter create . --platforms web` (non-destructive), then the web build succeeded.
- **Android SDK `cmdline-tools` missing / licenses unaccepted** (`flutter doctor`). → `yes | flutter build apk --debug` auto-accepted licenses and installed the missing SDK/CMake components; APK built. (Snag for the onboarding table at F001-T6.)

## Architectural decisions

- decision-log lines added (2026-07-14): beta vertical-slice built ahead of milestones; beta backend live with demo auth; beta shortcuts (inline photos / mock AI / dev-only); Firebase deps pinned to 2024 generation. No new ADR — the shortcuts are temporary debt, not durable architecture.

## Lessons learned

- The `AuthRepository`-style seam paid off again: making `DogRepository` an interface + fake kept every screen testable without Firebase, so the Firebase-free widget tests still pass with real screens driving Firestore providers.
- Pinning to a bleeding-edge FlutterFire major cost a debugging detour; the stable generation is the right default until a specific new feature demands a bump.

## Technical debt

- **Created:** TD-BETA-PHOTO (inline base64 photos), TD-BETA-AUTH (demo auth + open create rule, **S1**), TD-BETA-AI (mock recognition), TD-BETA-DEPS (pinned Firebase generation), TD-BETA-FLAVORS (dev-only, no flavors).
- **Resolved:** none.

## Current blockers

- **iOS device build needs a Mac** (ADR-0017) — verified on this Windows box via the web build instead.
- Android: **none** — `app-debug.apk` built successfully (155 MB debug). `flutter doctor` reported missing `cmdline-tools`, but piping `yes` into `flutter build apk` auto-accepted the SDK/CMake licenses and installed the missing components; first build ~12 min.

## Next recommended actions

1. Build + run the beta on a **Mac** (iOS) to satisfy the last M0 exit-criterion on a physical device.
2. Decide the **M1 boundary**: promote vs. rewrite the demo's register/community code; move photos to Cloud Storage ([TD-BETA-PHOTO](../tech-debt.md)).
3. Make **auth real** (enable Anonymous, swap the repository, restore the authed rule — [TD-BETA-AUTH](../tech-debt.md)).

## Open questions raised

- none (existing Q-007 on release platform still open).
