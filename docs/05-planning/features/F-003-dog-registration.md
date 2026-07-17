# F-003: Dog Registration Flow

> **Purpose:** Specifies the registration wizard — the flow that turns an anonymous street dog into a named public identity.
> **Class:** Living · **Status:** Active — wizard code complete 2026-07-17; real-dog registrations (DoD) outstanding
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

- [x] **F003-T1** — Wizard controller: step state machine + in-memory draft (`registerWizardProvider`, autoDispose); abandon = discard by construction — nothing is uploaded before completion, so there is nothing to clean *(M)* — done 2026-07-17
- [x] **F003-T2** — S-07a photos step composing F-004 (min 1 / max 5 shots — “2–5 recommended” in copy, one required so a fleeing dog doesn't kill the flow; thumbnails, remove/retake) *(M)* — done 2026-07-17
- [x] **F003-T3** — S-07b nose step composing F-005 (skip-with-warning sets `nosePrintStatus: skipped`; proceeding requires shots or an explicit skip) *(S)* — done 2026-07-17
- [x] **F003-T4** — S-07c details form: temperament vocab chips, collar + ear-notch tri-states with “what's this?” ABC explainer, free-text area label; validation per data model. **Geohash deliberately not captured at registration** (no location permission surface in M1; ADR-0008's geo signal is scanner-side at M3 — decision-log 2026-07-17) *(M)* — done 2026-07-17
- [x] **F003-T5** — S-07d confirm + creation: dog doc + all photo docs in **one Firestore `WriteBatch`** (rules use `getAfter` for the in-batch registrant check) — atomicity makes “no partial public state” a property, not a sequence; success → profile with snackbar celebration *(M)* — done 2026-07-17
  - [x] rollback path: a failed commit publishes nothing; wizard intact, designed error banner, retry offered (widget-tested)
- [x] **F003-T6** — Duplicate-guard hook: call point (first body photo added) + UI slot behind `kDuplicateGuardEnabled` (inert until M3/F-011) *(S)* — done 2026-07-17
- [x] **F003-T7** — Rules slice: `dogs` + `photos` create/update rules with schema validation (name/notes lengths, vocab membership, registrant-only, `breedEstimate`/`embedding` client-denied incl. tamper-on-update) + hermetic emulator tests (`tools/rules_suite.js`, incl. the atomic wizard batch) *(M)* — done 2026-07-17
- [x] **F003-T8** — Tests: state-machine units (gating per step, caps, skip/un-skip, abandon-discard) + widget drive of the full happy path and the skip/fail/retry path *(M)* — done 2026-07-17

## Acceptance criteria

- [ ] AC1: Complete flow on a real dog in ≤ 3 min: photos + nose + details → confirm → profile shows everything entered.
- [ ] AC2: Killing the app mid-wizard leaves zero public artifacts (no dog doc, no orphan Storage files beyond the completion sequence's tolerance).
- [x] AC3: Name empty → cannot proceed; notes > 280 chars → blocked; enum persistence enforced by rules (emulator-tested) — 2026-07-17.
- [ ] AC4: Skipping nose print warns, completes, and profile shows the re-capture nudge state.
- [~] AC5: Second account can view the created profile; cannot edit it — rules test done (emulator, 2026-07-17); the two-device manual check remains.
- [ ] AC6: Airplane mode at confirm → designed failure state, draft intact, retry succeeds when online.

## Definition of Done

Standard DoD + 5+ real street dogs registered on dev (M1 milestone-level work feeds `field-v1`) + feature index/M1 updated.

## Risks & mitigations

Flow friction killing completion rates (VQ2!) → keep required fields minimal (name only), everything else default-able · partial-state bugs → T5's sequence is the review focus; AC2 is the regression test.

## Expected outcome

"Give them a name" is a two-minute act of neighborhood care that produces an AI-ready, publicly discoverable identity — and the registration completion rate becomes measurable (target ≥ 60%).
