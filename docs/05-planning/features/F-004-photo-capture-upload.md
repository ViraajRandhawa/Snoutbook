# F-004: Photo Capture & Upload Pipeline

> **Purpose:** Specifies the shared image pipeline — capture/pick, normalize (resize · compress · EXIF-strip), upload — used by registration, nose prints, and scans.
> **Class:** Living · **Status:** Planned
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** M · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [ADR-0014](../../02-architecture/decisions/ADR-0014-client-side-image-compression.md) · [Frontend § camera](../../02-architecture/frontend.md#camera--images) · [Data Model § storage](../../02-architecture/data-model.md#cloud-storage-layout)

## Purpose

One pipeline, three consumers (registration photos, nose prints, scan captures). Centralizing it makes [ADR-0014](../../02-architecture/decisions/ADR-0014-client-side-image-compression.md)'s privacy guarantee (EXIF/GPS never leaves the device) a property of *code structure*, not developer discipline.

## User story

As any capture flow in the app, I want a single `captureAndPrepare()` path that returns an upload-ready, privacy-safe JPEG, so that no flow can accidentally ship metadata or megabytes.

## Scope

**In:** camera capture (viewfinder via `camera`), gallery pick, normalization (1280 px longest edge, JPEG q≈80, EXIF stripped), Storage upload with progress + retry, permission handling (camera denied explainer).
**Out:** nose-specific guidance overlay ([F-005](F-005-nose-print-capture.md)), scan viewfinder UX ([F-011](F-011-scan-and-identify.md)) — both consume this pipeline.

## Dependencies

- Requires: [F-001](F-001-project-scaffolding.md)
- Required by: F-003, F-005, F-011

## UX references

Capture surfaces are owned by consumer screens; this feature owns the permission-denied explainer state ([S-05 note](../../01-product/screens.md#s-05--scan-camera)).

## Tasks

- [ ] **F004-T1** — Capture module: `camera` viewfinder widget (reusable, parameterized overlay slot) + `image_picker` gallery path behind one interface *(M)*
- [ ] **F004-T2** — Normalization: `flutter_image_compress` resize/quality per ADR-0014 constants (app config); **verify EXIF+GPS absent from output bytes** — this is the privacy test *(M)*
- [ ] **F004-T3** — Upload module: Storage path per [layout](../../02-architecture/data-model.md#cloud-storage-layout), progress stream, bounded retry, cancellation on flow abandon *(M)*
- [ ] **F004-T4** — Permissions: camera/photos request flow, denied → explainer + settings deep-link *(S)*
- [ ] **F004-T5** — Tests: normalization unit tests on fixture images (dimensions, quality band, **EXIF-absent assertion** incl. a GPS-tagged fixture); upload retry logic with fake backend *(M)*

## Acceptance criteria

- [ ] AC1: A 12 MP GPS-tagged photo (camera or gallery) becomes ≤ ~500 KB typical / ≤ 4 MB always, 1280 px longest edge, with **zero EXIF fields** — verified by test and by manual inspection of an uploaded object.
- [ ] AC2: Upload of a normalized photo lands at the exact Storage path the photo doc references.
- [ ] AC3: Camera permission denied → explainer with settings deep-link; grant → capture works without restart.
- [ ] AC4: Mid-upload connectivity loss → retry succeeds; abandoning the owning flow cancels cleanly (no orphaned partial uploads).

## Definition of Done

Standard DoD + the privacy assertion (AC1) wired into the standard test suite so it can never silently regress.

## Risks & mitigations

`flutter_image_compress` EXIF behavior varying by platform/format → AC1's test is normative, HEIC-source fixtures included · low-end device memory pressure on large sources → stream/downsample before full decode where the plugin allows.

## Expected outcome

Every image PawID ever uploads is small, fast, and metadata-clean by construction — and three features share one tested pipeline instead of three divergent ones.
