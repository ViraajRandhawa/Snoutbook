# M5: Hardening & Beta

> **Purpose:** Defines milestone M5 — the app becomes trustworthy for unsupervised strangers: security audited, store-compliant, honest under failure, and in testers' hands.
> **Class:** Living · **Status:** Planned
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M4](M4-knowledge-and-history.md) · [Release Checklist](../../06-operations/release-checklist.md) · [Security](../../02-architecture/security.md)

## Goal

Everything that separates "works when I demo it" from "works when a stranger uses it": account lifecycle completion (deletion — Play policy *and* basic decency), a security-rules audit against a hostile-client mindset, every error/empty state exercised, performance sanity on cheap hardware, and the [Release Checklist](../../06-operations/release-checklist.md) executed to put a beta build in real testers' hands. Exit means the pilot can start.

## Implementation phases

1. **Phase 1 — Account lifecycle:** [F-014](../features/F-014-account-management.md)
2. **Phase 2 — Hardening passes:** security audit, failure-state sweep, performance pass (milestone-level work)
3. **Phase 3 — Ship:** release checklist → signed build → testers

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-014](../features/F-014-account-management.md) | Account management & deletion | P1 | Planned |

## Milestone-level work

- [ ] **Security audit:** every row of the [access table](../../02-architecture/security.md#authorization-firestore--storage-rules) re-verified via emulator tests + manual hostile attempts (raw REST calls with a user token trying: foreign-dog edits, embedding writes, oversized uploads, others' scans)
- [ ] **Failure-state sweep:** airplane mode, service killed, cold start, token expiry mid-flow, permission denials — every case lands on its designed experience ([Errors & Logging](../../04-engineering/errors-and-logging.md)), none on a spinner-forever or crash
- [ ] **Performance pass on a cheap device** (≤ ₹15k Android): scan p50 ≤ 10 s warm, registration wizard smooth, profile loads ≤ 2 s on 4G
- [ ] **Cost check:** dashboards + budget alerts live per [Costs](../../06-operations/costs.md); dev-phase spend reviewed
- [ ] Play developer account ready; data-safety form drafted from [Security § privacy](../../02-architecture/security.md#privacy-commitments)
- [ ] **[Release Checklist](../../06-operations/release-checklist.md) executed top to bottom** (it owns the ship gate; this milestone just schedules it)
- [ ] Crashlytics decision made (TD-002 closed: adopt or explicitly defer with reason)

## Exit criteria

- [ ] Account deletion works end-to-end per [deletion semantics](../../02-architecture/security.md#data-deletion): re-login impossible, private data gone, dogs persist as "a neighbor"
- [ ] Security audit findings: zero unresolved S1/S2
- [ ] Signed release build distributed to ≥ 5 external testers (Play internal testing track or APK); at least 3 have completed a real scan
- [ ] Release checklist signed off; `v0.5.0` tagged; pilot start declared in the dashboard
- [ ] All registries triaged: no Open S1 bugs, risks reviewed, debt honestly logged

## Risks specific to this milestone

Play review friction (data-safety form, camera permission justification — drafted early, milestone-level work above) · hardening discovering M1–M3 rework (that's the point — buffer expectations, log honestly) · tester recruitment slower than hoped (start recruiting during M4).

## Out of scope for this milestone

App Store *submission* (iOS is built & device-tested continuously on the Mac per [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md), but store-submission timing is [Q-007](../../07-tracking/open-questions.md); post-V1 by default) · scale/load work (pilot ≈ dozens of users) · any new product surface.
