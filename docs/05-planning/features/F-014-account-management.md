# F-014: Account Management & Deletion

> **Purpose:** Specifies settings, display-name editing, sign-out polish, and full account deletion with its community-identity semantics.
> **Class:** Living · **Status:** In progress — T1/T2/T3/T5 built 2026-07-31 (settings screen, deletion flow, ordered sequence, tests); **T4 open**, and nothing is device-verified
> **Milestone:** [M5](../milestones/M5-hardening-and-beta.md) · **Priority:** P1 · **Complexity:** M · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [S-11](../../01-product/screens.md#s-11--settings) · [Security § data deletion](../../02-architecture/security.md#data-deletion) · [Flow F](../../01-product/user-flows.md#flow-f--account-management)

## Purpose

Complete the account lifecycle honestly. Deletion is a Google Play policy requirement for release *and* basic decency — with one carefully-designed semantic: **dogs are community identities and survive their registrant** ([ADR-0012](../../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)); everything personal goes.

## User story

As a user leaving Snoutbook, I want my account and personal data genuinely gone — while the dogs I named keep their identities for the neighborhood.

## Scope

**In:** S-11 settings screen (identity display, display-name edit, sign out, version, safety-disclaimer + privacy links), deletion flow (typed confirmation, clear explanation of dog persistence, progress, terminal sign-out), the deletion sequence per [Security](../../02-architecture/security.md#data-deletion), re-auth handling for the sensitive operation.
**Out:** data export (post-V1 unless a tester demands it — then it's a decision), email/password change flows (Firebase's hosted flows suffice for pilot).

## Dependencies

- Requires: [F-002](F-002-accounts-and-auth.md); realistic data from M1–M4 features to delete against
- Required by: [Release Checklist](../../06-operations/release-checklist.md) (Play data-safety compliance)

## Tasks

- [x] **F014-T1** — S-11 settings: identity, display-name edit (updates `users/{uid}`, reflected in attributions), sign out, version, links *(S)*
- [x] **F014-T2** — Deletion UX: explanation copy (what goes, what persists and why), type-DELETE confirmation, progress, terminal state → sign-in *(M)*
- [x] **F014-T3** — Deletion sequence: scans docs + scan photos → `users/{uid}` → strip `registeredBy` across their dogs → Auth record; ordered, resumable-on-retry, each step logged *(M)*
  - [x] recent-login requirement handled: prompt re-auth when Firebase demands it
- [ ] **F014-T4** — Verification tooling: a dev checklist/script asserting post-deletion state (no scans, no user doc, dogs attributed "a neighbor", Auth login impossible) *(S)*
- [x] **F014-T5** — Tests: sequence units with fakes (incl. mid-sequence failure → retry converges); rules re-checks for the stripped-attribution state *(M)*

## Acceptance criteria

- [ ] AC1: Deletion end-to-end: re-login impossible; `users/{uid}` and all their scans + scan photos gone (console-verified); their dogs remain public with "Registered by a neighbor".
- [ ] AC2: Deletion explanation states dog persistence *before* confirmation; typing DELETE is required; cancel is unharmed.
- [ ] AC3: Mid-sequence network failure → retry completes the remainder; no state where Auth is deleted but personal data survives.
- [ ] AC4: Display-name edit propagates to profile attributions.
- [ ] AC5: Stale session (re-auth required) → designed re-auth prompt, then deletion proceeds.

## Definition of Done

Standard DoD + deletion semantics copy reviewed against [Security](../../02-architecture/security.md#data-deletion) + Play data-safety form answers drafted from reality + feature index/M5 updated.

## Risks & mitigations

Client-driven multi-step deletion is interruptible → T3's ordering puts irreversible-last (Auth deletion final); T4's checker + AC3 make partial states visible; if pilot shows real orphan rates, a Functions-based server-side path is the documented escalation ([ADR-0004's](../../02-architecture/decisions/ADR-0004-firebase-backend.md) revisit trigger).

## Expected outcome

Leaving Snoutbook is clean and honest — and Bruno keeps his name even when the person who gave it moves on. Release-blocking compliance: satisfied.
