# F-011: Scan & Identify (End-to-End)

> **Purpose:** Specifies the core loop — scan camera, analysis, band-driven verdict UX, profile/registration handoffs, and scan recording.
> **Class:** Living · **Status:** Active
> **Milestone:** [M3](../milestones/M3-scan-and-identify.md) · **Priority:** P1 · **Complexity:** L (UI flow + integration + calibration support) · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Flow C](../../01-product/user-flows.md#flow-c--scan-a-dog-the-core-loop) · [S-05/S-06](../../01-product/screens.md#s-05--scan-camera) · [ADR-0010](../../02-architecture/decisions/ADR-0010-confidence-bands.md) · [Confidence & Matching](../../03-ai/confidence-and-matching.md)

## Purpose

Everything before this feature was preparation; this *is* the product: See Dog → Scan Dog → Meet Dog, in the emotional register each verdict deserves. It composes F-004's capture, F-010's search, and F-006's profile into the loop the [vision](../../01-product/vision.md) promises — and it generates the labeled data (band + user confirmations) that makes the system smarter.

## User story

As anyone meeting a dog, I want to point my phone at it and within seconds either meet it by name, pick it from a short lineup, or be invited to name it myself — and trust that the app never confidently lies to me.

## Scope

**In:** scan camera screen, analyze-call client (multipart + optional scanner geohash), staged progress + `WARMING_UP` experience, all five S-06 result states ([ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md) added LOW/weak), escape hatches, scan-record writes (every outcome), scan-photo upload, weak/no-match → registration handoff (photo pre-filled), duplicate-guard activation in the wizard, home-screen scan entry polish.
**Out:** threshold *values* (milestone-level calibration work — this feature renders whatever bands the service returns), scan history UI ([F-013](F-013-my-dogs-and-history.md)).

## Dependencies

- Requires: [F-010](F-010-embedding-and-search.md), [F-006](F-006-dog-profile.md), [F-004](F-004-photo-capture-upload.md), [F-003](F-003-dog-registration.md) (handoff target)
- Required by: [F-013](F-013-my-dogs-and-history.md) (records to list); the pilot

## UX references

[Flow C](../../01-product/user-flows.md#flow-c--scan-a-dog-the-core-loop) · [S-05](../../01-product/screens.md#s-05--scan-camera), [S-06](../../01-product/screens.md#s-06--scan-result) — S-06's copy per band is the UX contract; deviations go back into that doc first.

## Tasks

- [~] **F011-T1** — AI client: typed `/v1/analyze` call (multipart, auth header, timeout, `WARMING_UP` bounded auto-retry) mirroring the [spec](../../02-architecture/api-spec.md#post-v1analyze); error → AppError mapping *(M)* — **partial, 2026-07-23:** `AiClient` (`app/lib/data/ai_client/ai_client.dart`) does the multipart call + auth header + band/candidate mapping, wired into `ScanController`/`scan_screen`, replacing `MockRecognitionService` ([TD-BETA-AI](../../07-tracking/tech-debt.md) resolved). **Updated same day** after a real field test surfaced that 422 quality-gate rejections (`NO_DOG_DETECTED`/`LOW_QUALITY`) were falling into the generic error state instead of a helpful retake message: added a `ScanOutcome.rejected` result path with reason-specific S-06-style copy, a bounded `503 WARMING_UP` retry (cold start, min-instances=0), and a one-shot token refresh on `401`. **Extended 2026-07-26:** the scan now attaches the scanner's coarse geohash (`core/location/location_service.dart` — null on any failure, never blocking), and the result card renders "usually seen around here" when the service reports `candidates[].nearby == true` (only when explicitly true; an omission means unknown, not "far"). **Extended 2026-07-27** ([ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)): band → outcome mapping gained `ScanOutcome.weak` (a `low` band now carries its closest dog rather than collapsing to no-match), and the client walks the candidate list for the best *locally-known* dog instead of giving up when only the top one is missing. `app/test/ai_client_test.dart` pins all of it (6 tests: one per band + fall-through + empty + 422). **Remaining:** no dedicated `AppError` mapping tests, no `429 RATE_LIMITED` handling beyond a generic error
- [ ] **F011-T2** — S-05 scan camera: F-004 viewfinder + framing guide + gallery path; capture → analyzing state *(M)*
- [ ] **F011-T3** — Analyzing experience: staged copy, cold-start variant after 5 s, cancel *(S)*
- [ ] **F011-T4** — S-06 HIGH: hero reveal ("Meet Bruno") → profile; "Not this dog?" → candidate list → no-match path *(M)*
- [ ] **F011-T5** — S-06 MID: top-3 candidate cards; selection → profile + `uncertain_confirmed` record; "None of these" → no-match block + `uncertain_none` *(M)*
- [~] **F011-T6** — S-06 LOW/weak + NO-MATCH + REJECTED: registration handoff with scan photo pre-filled as first body shot; reason-specific retake tips *(M)* — **partial, 2026-07-27:** [ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md) split the old NO-MATCH state in two. LOW/weak ("Closest we know" + `N% similar` + hedge + register CTA) and the empty-gallery NO-MATCH state are both built, as are the reason-specific retake tips (done earlier under T1). **Remaining:** the handoff still opens the wizard without pre-filling the scan photo
- [ ] **F011-T7** — Scan records: every outcome writes its [scan doc](../../02-architecture/data-model.md#scansscanid) (+ photo upload to `scans/`); outcome taxonomy exactly per data model *(M)*
- [ ] **F011-T8** — Duplicate-guard live: wizard's inert hook (F003-T6) now calls analyze after first body photo; strong result → "Is this already Bruno?" interstitial *(S)*
- [ ] **F011-T9** — Tests: scan state machine units (every band + every error); widget tests per S-06 state with stubbed client; integration test of the full loop against a stubbed service *(L)*

## Acceptance criteria

- [ ] AC1: **The demo:** dog registered on phone A; phone B scans it (different day, street conditions) → HIGH → "Meet <name>" → profile. ([M3's exit criterion](../milestones/M3-scan-and-identify.md#exit-criteria), owned here.)
- [ ] AC2: MID: picking the right candidate opens its profile and records `uncertain_confirmed` with `matchedDogId`; "None of these" records `uncertain_none`.
- [ ] AC3: Unknown dog → LOW/weak (closest dog shown as `N% similar`, never asserted) or NO-MATCH when nothing is registered → "Register this dog" → wizard opens with the scan photo pre-filled → completing creates the dog and lands on its profile.
- [ ] AC4: No-dog photo → REJECTED with the correct tip; airplane mode → designed failure; cold service → patient message then result, all ≤ 30 s.
- [ ] AC5: Every scan (all outcomes, incl. rejected/error) produces exactly one correct scan record; p50 capture→verdict ≤ 10 s warm on mobile data.
- [ ] AC6: Duplicate-guard: registering an already-registered dog surfaces the interstitial; proceeding anyway is still possible (user override wins).
- [ ] AC7: No scan ever ends on "no match found" while any dog is registered ([ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)); and a LOW result's copy never reads as an identification.

## Definition of Done

Standard DoD + field-protocol outcomes logged ([Testing Strategy](../../04-engineering/testing-strategy.md#manual-field-protocol-m3-the-meet-bruno-gate)) + demo video/notes in the devlog (this is the moment — record it).

## Risks & mitigations

False-HIGH on a lookalike in the field → calibration + margin rule own prevention; this feature owns the *escape hatch* being obvious · handoff seams (scan→register photo reuse) leaking abstraction → the pre-filled photo goes through the same F-004 normalize-once path, no special case.

## Expected outcome

The product exists: a stranger's phone turns "a random stray" into "Bruno" in under ten seconds — honestly, or not at all.
