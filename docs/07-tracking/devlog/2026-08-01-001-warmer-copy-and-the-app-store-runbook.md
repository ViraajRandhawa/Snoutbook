# Devlog 2026-08-01-001: Warmer copy, and an honest App Store runbook

> **Purpose:** Records development session 001 of 2026-08-01.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [Store Submission Pack](../../06-operations/store-submission/README.md) · [App Store Runbook](../../06-operations/store-submission/app-store-runbook.md) · [Screens](../../01-product/screens.md)

| Field | Value |
|---|---|
| **Date** | 2026-08-01 |
| **Session objective** | Warm the app's voice for release, remove testing disclaimers, then answer "am I ready to publish?" with evidence rather than memory |
| **Time spent** | ~3h |
| **Overall project progress** | M1 active; store *paperwork* complete, store *preconditions* are not |
| **Confidence level** | High in the build; Low in the claim that it should go to the public store today — see Blockers |

## Tasks completed

- Copy rework across home, scan, my-dogs, register and settings (commit `0bc9b1e`)
- Removed the `_MockBanner` "🧪 Real AI, unvalidated" testing disclaimer from the scan screen
- Wrote [app-store-runbook.md](../../06-operations/store-submission/app-store-runbook.md) — the ordered iOS submission sequence
- Re-measured every gate rather than quoting the last session's numbers
- Set the iOS target to iPhone-only
- Closed [BUG-030](../bugs.md) (the row still said "the script is still wrong" after the script had been fixed)

## Features progressed

- F-014 Account management: no change — T4 (real-account verification) still open and now on the runbook's critical path

## Architecture changes

None. `AppEnv.prod` remains a seam with nothing behind it — which is [store-submission README § 4](../../06-operations/store-submission/README.md), filed this session.

## Files modified

- `app/lib/features/{home,scan,dogs,register,settings}/presentation/*.dart` — voice
- `app/ios/Runner.xcodeproj/project.pbxproj` — `TARGETED_DEVICE_FAMILY` `"1,2"` → `"1"` (3 configurations)
- `docs/06-operations/store-submission/{README.md,app-store-runbook.md}`
- `docs/01-product/screens.md` — Voice section
- `docs/06-operations/beta-testing.md` — removed a stale "scan recognition is a demo" claim
- `docs/07-tracking/bugs.md` — BUG-030 status

## Problems encountered → solutions

- **Problem:** The iOS target shipped as `TARGETED_DEVICE_FAMILY = "1,2"` — iPhone *and* iPad. → **Solution:** Set to `"1"`. Two consequences avoided, both discovered by reading the runbook's own screenshot section: App Store Connect makes a 13" iPad screenshot set **mandatory** for an iPad-capable app, and App Review would have run PawID on hardware it has never been launched on. Verified in the built bundle: `UIDeviceFamily => [1]`. Reversible in one line if iPad is ever wanted.

- **Problem:** "Is the deployed service healthy?" could not be answered — the URL in `release-signing.md` 404s, and the health path is `/v1/healthz`, not `/healthz`. → **Solution:** Resolved the live URL via `gcloud run services list`. Service is healthy: `cascade-ssdlite-frcnn-v1`, `dinov2-s-v2`, `indexSize: 22`, `2026-07-e`. The doc's URL is stale and should be checked next time it is used.

- **Problem:** `flutter analyze` at the app root reports **7,557 issues**, all from `build/ios/SourcePackages/checkouts/flutterfire` — a vendored checkout, not our code. → **Solution:** The meaningful invocation is `flutter analyze lib test integration_test test_driver`, which is clean. Worth knowing before someone panics at the number.

- **Problem:** BUG-030's status column still read "the script is still wrong" although the same row's own text ended with "**Fixed 2026-07-31:** `--refresh-breed`". → **Solution:** Status corrected. A registry that contradicts itself in one row is worse than one that is merely behind.

## Architectural decisions

Two decision-log lines added; no ADR. The iPhone-only choice is a target setting, not an architecture, and is trivially reversed.

## Lessons learned

- **The submission blocker was in a build setting nobody had read.** Everything in the store pack had been reviewed for *content* — copy, declarations, screenshots — and the thing that would have cost a rejection round was one Xcode key that has been wrong since `flutter create`. Writing the procedure end-to-end is what surfaced it; reviewing the artefacts never would have.
- **Re-measure at the moment of the claim.** "Am I ready" is a question about *now*. Every number in the runbook's status table was taken this session, and one of them (BUG-030) contradicted the registry.

## Technical debt

- **Created:** none
- **Resolved:** none

## Current blockers

1. **Apple Developer Program membership** (US$99/yr) — owner-only, 24–48h queue for Individual enrolment. Nothing in Phases 2–6 can start without it. This is the single longest-lead item.
2. **No production backend.** The app compiles against `pawid-ai-dev` in `pawid-app-dev2`. `pawid-app-prod2` has an empty Firestore in `asia-south1`, Cloud Run not enabled, and no `firebase_options_prod.dart`. Runbook Phase 1.
3. **Account deletion never run against a live account** ([F014-T4](../../05-planning/features/F-014-account-management.md)) — and Guideline 5.1.1(v) is the most-cited rejection for apps with sign-in.
4. **[BUG-032](../bugs.md) open** — a scan card named a dog the service never ranked. Rare, unreproduced, mechanism unestablished, and a *confident wrong identification* is [R-001](../risks.md).
5. **Privacy policy unpublished** — three placeholders, and both stores require a live public URL.
6. **[Q-002](../open-questions.md)** — the name is unchecked against trademark, and a bundle ID can never be changed after the first upload.

## Next recommended actions

1. **Buy the Apple Developer Program membership today.** It is the only blocker with a queue, and everything else can proceed in parallel while it clears.
2. **Stand up `pawid-app-prod2`** — enable Cloud Run, deploy rules/indexes, deploy the AI service at `--max-instances 1` ([BUG-010](../bugs.md)), generate `firebase_options_prod.dart`, wire `AppEnv.prod`.
3. **Instrument BUG-032** — log the resolved `dogId` beside the rendered name, re-run the app-driven loop until it recurs. The leading hypothesis is the scan screen retaining a previous result while a new request is in flight.

## Open questions raised

None new. [Q-002](../open-questions.md) moved from "should answer" to "blocks the first upload" — a bundle ID is permanent, so the name has to be settled *before* Phase 2, not before launch.
