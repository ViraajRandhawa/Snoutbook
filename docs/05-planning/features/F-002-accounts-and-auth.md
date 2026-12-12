# F-002: Accounts & Authentication

> **Purpose:** Specifies account creation, sign-in/out, and the auth gate — the identity layer every write path requires.
> **Class:** Living · **Status:** Active — code complete 2026-07-17; awaiting console provider enablement + on-device ACs
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** M · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Flow A](../../01-product/user-flows.md#flow-a--first-run--account) · [Screens S-01–S-03](../../01-product/screens.md) · [Security](../../02-architecture/security.md#authentication)

## Purpose

Snoutbook's writes (register, scan records) need accountable identities; its reads mostly don't ([ADR-0012](../../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)). This feature delivers the minimum honest account system: two sign-in methods, a user profile document, and a gate that routes by auth state.

## User story

As a new user, I want to get into the app in under a minute with an account I already have (Google) or a simple email signup, so that I can register or scan a dog without friction.

## Scope

**In:** email/password + Google sign-in, account creation with display name, sign-out, auth-gate routing, `users/{uid}` document lifecycle, password reset via Firebase's standard email flow.
**Out:** account deletion & display-name editing ([F-014](F-014-account-management.md)), phone auth, email verification (accepted risk — [Security](../../02-architecture/security.md#authentication)).

## Dependencies

- Requires: [F-001](F-001-project-scaffolding.md) Done
- Required by: F-003…F-014 (everything authenticated)

## UX references

[Flow A](../../01-product/user-flows.md#flow-a--first-run--account) · Screens [S-01](../../01-product/screens.md#s-01--splash-auth-gate), [S-02](../../01-product/screens.md#s-02--sign-in), [S-03](../../01-product/screens.md#s-03--create-account)

## Tasks

- [x] **F002-T1** — Auth repository: sign-in (email, Google via `signInWithProvider`/`signInWithPopup` — no extra sign-in package), create account, sign-out; SDK errors mapped to the app's `AuthFailureKind` vocabulary ([Errors & Logging](../../04-engineering/errors-and-logging.md#app-error-taxonomy-dart)). Guest (anonymous) path retained for beta continuity *(M)* — done 2026-07-17
- [x] **F002-T2** — `users/{uid}` lifecycle: `UserRepository.ensureProfile` creates on first sign-in (any method) and self-heals on every app start, per [Data Model](../../02-architecture/data-model.md#usersuserid) *(S)* — done 2026-07-17
- [x] **F002-T3** — Screens S-01/S-02/S-03 with all states (submitting, inline auth errors incl. wrong-password/email-in-use/weak-password, no-network); router redirect extended with `/signup` *(M)* — done 2026-07-17
- [x] **F002-T4** — First-run hint overlay on HOME (one-time flag via `shared_preferences`) *(S)* — done 2026-07-17; **removed 2026-11-13** (plain-copy pass: the HOME cards now say what the hint said)
- [x] **F002-T5** — Rules slice: `users` rules with shape validation (displayName 1–40, no extra fields — no email mirroring) + hermetic emulator tests in `tools/rules_suite.js` *(S)* — done 2026-07-17
- [x] **F002-T6** — Tests: controller unit tests (incl. Google-cancel → idle, profile-write failure never blocks sign-in); widget tests for S-02/S-03 flows and error states *(M)* — done 2026-07-17

## Acceptance criteria

- [ ] AC1: Fresh install → Google sign-in → lands on HOME with `users/{uid}` created; kill + relaunch skips sign-in.
- [ ] AC2: Email path: create account (name, email, ≥ 8-char password) → HOME; sign-out → S-02; sign back in works.
- [ ] AC3: Wrong password shows an inline human message (no code, no dialog wall); airplane mode shows the no-connection state with retry.
- [x] AC4: Rules tests prove: user A cannot write `users/{B}`; unauthenticated cannot read `users` — emulator suite, 2026-07-17.
- [ ] AC5: Password-reset email flow completes round-trip on a real inbox.

## Definition of Done

Standard DoD ([template](../../00-meta/templates/template-feature.md#definition-of-done)) + demoed on a physical iPhone (via Mac build, [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md)) with a real Google account + feature index/M1 updated.

## Risks & mitigations

Google sign-in native config friction (iOS URL scheme / reversed client ID — the primary path; Android SHA keys) → follow FlutterFire docs exactly, record the working steps in Onboarding snags · users abandoning at email forms → Google button placed first ([S-02](../../01-product/screens.md#s-02--sign-in)).

## Expected outcome

Any stranger with a phone gets from install to an authenticated HOME in under a minute, and every subsequent write in the system has an owner.

## Remaining to Done (owner/console/device — code is complete)

- **Console:** enable **Email/Password** and **Google** providers on `pawid-app-dev` (Authentication → Sign-in method). Until then both paths surface the honest `signInDisabled` state; guest sign-in keeps the app usable.
- AC1/AC2 end-to-end on a device with the providers enabled (Google demo on physical iPhone per DoD).
- AC5 password-reset round-trip on a real inbox.
