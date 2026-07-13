# F-003: Dog Registration Flow

> **Purpose:** Specifies the registration wizard — the flow that turns an anonymous street dog into a named public identity.
> **Class:** Living · **Status:** Planned
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** L (largest M1 feature — tasks are session-sized) · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Flow B](../../01-product/user-flows.md#flow-b--register-a-dog-deliberate) · [Screens S-07](../../01-product/screens.md#s-07--registration-wizard-three-steps-one-route) · [Data Model](../../02-architecture/data-model.md#dogsdogid)

## Purpose

The write half of *See → Scan → Meet*: capture photos, nose print, and details into a durable public profile in ~2 minutes. Everything the AI later indexes is born here — capture quality here *is* identification quality later. Serves goals G2/G3 ([Goals](../../01-product/goals-and-metrics.md#v1-goals)).

## User story

As a person who knows a street dog, I want to give it a name and a real profile in a couple of minutes, so that anyone who meets it can know who it is.

## Scope

**In:** three-step wizard (photos → nose → details) + confirm; draft state; atomic completion (nothing partial public); details form per data model (name, sex, age band, temperament tags, ear-notch, collar, notes, optional area); success handoff to the profile.
**Out:** photo/nose capture mechanics ([F-004](F-004-photo-capture-upload.md)/[F-005](F-005-nose-print-capture.md) — this feature *composes* them), duplicate-guard live behavior (hook here, wired in M3 by [F-011](F-011-scan-and-identify.md)), editing after creation ([F-006](F-006-dog-profile.md)).

## Dependencies

- Requires: [F-002](F-002-accounts-and-auth.md), [F-004](F-004-photo-capture-upload.md), [F-005](F-005-nose-print-capture.md)
- Required by: [F-006](F-006-dog-profile.md) (content to show), [F-011](F-011-scan-and-identify.md) (no-match handoff), M2 indexing

## UX references

[Flow B](../../01-product/user-flows.md#flow-b--register-a-dog-deliberate) · [S-07a–d](../../01-product/screens.md#s-07--registration-wizard-three-steps-one-route)

## Tasks

- [ ] **F003-T1** — Wizard controller: step state machine, draft holding captured images + form fields; abandon = discard (uploads deferred to completion where feasible; any early uploads cleaned) *(M)*
- [ ] **F003-T2** — S-07a photos step composing F-004 capture (2–5 shots, thumbnails, remove/retake) *(M)*
- [ ] **F003-T3** — S-07b nose step composing F-005 (skip-with-warning sets `nosePrintStatus: skipped`) *(S)*
- [ ] **F003-T4** — S-07c details form: controlled vocab chips, ear-notch tri-state with "what's this?" explainer, area picker writing geohash-5 + label ([ADR-0008](../../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)); validation per data model *(M)*
- [ ] **F003-T5** — S-07d confirm + creation: dog doc + photo docs + Storage uploads in a completion sequence that can't leave partial public state; success → profile with celebration state *(M)*
  - [ ] rollback path: any upload failure → wizard intact, nothing public, retry offered
- [ ] **F003-T6** — Duplicate-guard hook: after first body photo, call point + UI slot exist behind a flag (inert until M3) *(S)*
- [ ] **F003-T7** — Rules slice: `dogs` + `photos` create/update rules + emulator tests (schema validation, registrant-only writes, embedding fields client-denied) *(M)*
- [ ] **F003-T8** — Tests: wizard state machine unit tests (incl. abandon/failure paths); widget test per step *(M)*

## Acceptance criteria

- [ ] AC1: Complete flow on a real dog in ≤ 3 min: photos + nose + details → confirm → profile shows everything entered.
- [ ] AC2: Killing the app mid-wizard leaves zero public artifacts (no dog doc, no orphan Storage files beyond the completion sequence's tolerance).
- [ ] AC3: Name empty → cannot proceed; notes > 280 chars → inline validation; all enum fields persist exactly per [Data Model](../../02-architecture/data-model.md#dogsdogid).
- [ ] AC4: Skipping nose print warns, completes, and profile shows the re-capture nudge state.
- [ ] AC5: Second account can view the created profile; cannot edit it (rules test + manual).
- [ ] AC6: Airplane mode at confirm → designed failure state, draft intact, retry succeeds when online.

## Definition of Done

Standard DoD + 5+ real street dogs registered on dev (M1 milestone-level work feeds `field-v1`) + feature index/M1 updated.

## Risks & mitigations

Flow friction killing completion rates (VQ2!) → keep required fields minimal (name only), everything else default-able · partial-state bugs → T5's sequence is the review focus; AC2 is the regression test.

## Expected outcome

"Give them a name" is a two-minute act of neighborhood care that produces an AI-ready, publicly discoverable identity — and the registration completion rate becomes measurable (target ≥ 60%).
