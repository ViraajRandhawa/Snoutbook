# F-004: Photo Capture & Upload Pipeline

> **Purpose:** Specifies the shared image pipeline — capture/pick, normalize (resize · compress · EXIF-strip), upload — used by registration, nose prints, and scans.
> **Class:** Living · **Status:** Active — pipeline + privacy test done 2026-07-17; Storage upload deferred with TD-BETA-PHOTO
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

- [x] **F004-T1** — Capture behind one interface: `imageCaptureProvider` → `captureAndPrepare()` (camera + gallery via `image_picker`; the scan screen's `camera` viewfinder remains the live-preview surface) *(M)* — done 2026-07-17
- [x] **F004-T2** — Normalization per ADR-0014 constants (1280 px / q80) in **pure Dart** (`package:image`, decision-log 2026-07-17 — chosen over the `flutter_image_compress` plugin so the privacy assertion runs in the VM test gates on any machine); **EXIF+GPS verified absent from output bytes** *(M)* — done 2026-07-17
- [~] **F004-T3** — Upload: photo *documents* land atomically in the wizard's batch with `inlineData` (base64) in place of `storagePath` — Cloud Storage needs billing/console provisioning ([TD-BETA-PHOTO](../../07-tracking/tech-debt.md)). The doc shape already carries `storagePath` as the alternate (rules accept exactly one), so the Storage adapter slots in without schema change. Progress/retry arrive with real uploads *(M)*
- [ ] **F004-T4** — Permissions: camera/photos request flow, denied → explainer + settings deep-link *(S)* — needs a physical device to verify; `image_picker` drives the OS prompts today
- [x] **F004-T5** — Tests: normalization units on a synthetic GPS+device-tagged fixture — dimensions (landscape/portrait/no-upscale), size reduction, **EXIF-absent assertion (GPS/image/exif IFDs all empty)**, garbage-bytes failure. In the standard gates *(M)* — done 2026-07-17 (upload-retry tests follow the Storage adapter)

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

Every image Snoutbook ever uploads is small, fast, and metadata-clean by construction — and three features share one tested pipeline instead of three divergent ones.
