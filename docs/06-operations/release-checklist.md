# Release Checklist — V1

> **Purpose:** The gate between "M5 looks done" and "strangers are using Snoutbook" — every check that must pass before a release ships, in order.
> **Class:** Stable (checklist definition; each execution is copied into a devlog entry) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [M5](../05-planning/milestones/M5-hardening-and-beta.md) · [Deployment](deployment.md) · [Goals & Metrics](../01-product/goals-and-metrics.md)

Execution rule: copy this list into the release session's devlog entry and check items **there** (this document stays pristine). Two tiers: **Beta** (internal-testing track, end of M5) runs everything except the Production-only section; **Production/v1.0.0** runs all of it. A failed item stops the release — no "ship it and fix forward" for gate items.

## 1. Code & quality

- [ ] All P1 features of every milestone: Done, with acceptance criteria demonstrably passing
- [ ] Zero Open S1/S2 bugs ([bugs.md](../07-tracking/bugs.md)); S3s triaged with honest Won't-fix reasons where applicable
- [ ] All test suites green: `flutter analyze` + `flutter test`, `ruff check` + `mypy` + `pytest` (incl. `-m slow` smoke), rules emulator tests
- [ ] [Field protocol](../04-engineering/testing-strategy.md#manual-field-protocol-m3-the-meet-bruno-gate) re-run on the release build: register + same-day scan + different-day scan + lookalike + poor light — outcomes logged

## 2. Security & privacy

- [ ] Security-rules audit current (M5's hostile-client pass) with zero unresolved findings
- [ ] EXIF/GPS-strip verification on the release build (upload → inspect object metadata — [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md))
- [ ] Account deletion verified end-to-end on prod-shaped data ([F-014 AC1](../05-planning/features/F-014-account-management.md#acceptance-criteria))
- [ ] No secrets in repo/app bundle (grep sweep + `.gitignore` review); dev-mode flags (`STUB_PIPELINE`, auth toggles) provably off in prod builds
- [ ] Safety disclaimer + privacy note reachable in-app (S-11) and accurate to what the system actually does

## 3. Infrastructure

- [ ] Prod Firebase: rules + indexes deployed from repo; `breeds` seeded and spot-checked; quotas/budget alerts armed ([Costs](costs.md))
- [ ] Prod AI service (`pawid-ai`) deployed, pinned to the release git SHA; `/healthz` correct (`modelIds`, `indexSize`); cold + warm latency measured within budget
- [ ] Threshold/weight config on prod = calibrated values (decision-log cross-check)
- [ ] Rollback rehearsed once: traffic-shift the prod service to previous revision and back ([Deployment](deployment.md#ai-service-cloud-run))

## 4. App build

- [ ] Version bumped per [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md); repo tagged; release notes written (plain human words)
- [ ] Signed release build (prod flavor) installed fresh on ≥ 2 physical devices (one low-end): full loop exercised — account → register → scan → meet
- [ ] Fresh-install permission flows correct (camera denial → designed explainer)
- [ ] Offline/failure sweep on the release build: airplane mode, service unreachable, cold start — every state is a designed one

## 5. Store (Production only)

- [ ] Play listing: honest screenshots, description without safety over-claims (reviewed against [Principle 5](../01-product/product-principles.md#5-honest-machine-humble-claims))
- [ ] Data-safety form matches [Security § privacy](../02-architecture/security.md#privacy-commitments) exactly; account-deletion URL/flow declared
- [ ] Camera + (optional) location permission declarations justified; target API level current
- [ ] Staged rollout plan set (start ≤ 20%)

## 6. Docs & Dev OS

- [ ] Dashboard reflects release state; roadmap position updated
- [ ] Known-limitations honest and current (testers will find them anyway — say them first)
- [ ] Devlog release entry: checklist execution copy, build fingerprints, who has the keystore
- [ ] Docs freeze check: architecture docs describe *shipped* reality (no "will be" left for shipped features — [Prompt P-08](../00-meta/prompt-library.md#p-08--documentation-consistency-audit) sweep)

## 7. Pilot readiness (Beta tier)

- [ ] ≥ 5 testers installed and signed in; ≥ 3 completed a real outdoor scan
- [ ] Feedback path exists and is stated in-app copy or onboarding message (even just a WhatsApp group — decision-logged)
- [ ] [Success-metric](../01-product/goals-and-metrics.md#success-metrics) collection verified: the Firestore queries that measure the pilot actually return the numbers

**Ship.** Then: watch the first ten real scans like a hawk, and write the devlog entry the same day.
