# F-005: Nose Print Capture

> **Purpose:** Specifies the guided macro capture of dog nose prints — the biometric archive V1 stores but does not yet match.
> **Class:** Living · **Status:** Active — wizard step + skip/nudge/re-capture done 2026-07-17; field test (T5) is the remaining deliverable
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** M · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [ADR-0009](../../02-architecture/decisions/ADR-0009-nose-print-capture-now.md) · [F-004](F-004-photo-capture-upload.md) · [S-07b](../../01-product/screens.md#s-07--registration-wizard-three-steps-one-route)

## Purpose

Build the nose-print archive from dog #1 ([ADR-0009](../../02-architecture/decisions/ADR-0009-nose-print-capture-now.md): capture now, match later) and generate the field data that answers VQ4 — *can strangers actually capture usable nose macros from street dogs?* The capture UX is the product here; a blurry archive answers VQ4 with "no" by default.

## User story

As someone registering a dog, I want clear guidance to photograph its nose up close, so that the dog's most unique biometric is preserved even though I don't know why yet — and I want to skip it when the dog won't cooperate.

## Scope

**In:** guided macro capture screen (circle-fill overlay, live tips), 1–3 shots, per-shot accept/retake with zoomed preview, skip-with-warning, `type: nose` photo docs + `nosePrintStatus` on the dog, capture-tips content (daylight, steady, ~10 cm, wait for calm).
**Out:** any nose matching or nose-specific server processing (research track — [AI Roadmap](../../03-ai/ai-roadmap.md#horizon-2--research-tracks-unproven-bounded-experiments)), automated quality scoring (V1 review is manual, M2 milestone-level work).

## Dependencies

- Requires: [F-004](F-004-photo-capture-upload.md) (pipeline; nose uses the same normalization)
- Required by: [F-003](F-003-dog-registration.md) (wizard step), M2's nose-quality review

## UX references

[S-07b](../../01-product/screens.md#s-07--registration-wizard-three-steps-one-route) · re-capture nudge on [S-08](../../01-product/screens.md#s-08--dog-profile)

## Tasks

- [x] **F005-T1** — Guided capture step (S-07b): capture-tips card (daylight / ~10 cm / steady / calm) always visible + F-004 pipeline capture; the scan screen's nose-reticle viewfinder remains the live-overlay surface (device-camera work continues there) *(M)* — done 2026-07-17
- [x] **F005-T2** — Shot review: tap-to-zoom preview (`InteractiveViewer`, "ridges visible?"), remove/retake, up to 3 accepted shots *(S)* — done 2026-07-17
- [x] **F005-T3** — Persistence: `type: nose` photo docs (inline data pending Storage — TD-BETA-PHOTO) + `nosePrintStatus: captured|skipped`, committed in the wizard's atomic batch *(S)* — done 2026-07-17
- [ ] **F005-T4** — Skip path: warning copy (honest: "helps future identification"), profile nudge state, re-capture entry from profile (registrant only) *(S)*
- [ ] **F005-T5** — Field test: nose-capture attempts on ≥ 5 real street dogs; success/skip/quality notes recorded in the devlog → seeds M2's review *(M)*

## Acceptance criteria

- [ ] AC1: Happy path: guided capture → 1–3 accepted shots → nose photo docs + `nosePrintStatus: captured`; images show the nose filling most of the frame.
- [ ] AC2: Skip → warning → registration completes; profile shows the nudge; re-capture from profile updates status to `captured`.
- [ ] AC3: Nose images pass through the same normalization pipeline (EXIF-free, size-capped) as all photos.
- [ ] AC4: Capture tips render on first use and are re-reachable.

## Definition of Done

Standard DoD + F005-T5's field notes written (they are this feature's real deliverable alongside the code).

## Risks & mitigations

**R-003 is this feature:** street dogs may not tolerate 10 cm phone proximity → skip path keeps registration alive; field notes tell us the truth early · macro focus quality varies wildly by device → tips + zoomed review put a human quality gate in the loop.

## Expected outcome

Every cooperative registered dog contributes to a growing, well-captured nose-print archive — and by M2 we have honest field data on whether this biometric has a future in Snoutbook.
