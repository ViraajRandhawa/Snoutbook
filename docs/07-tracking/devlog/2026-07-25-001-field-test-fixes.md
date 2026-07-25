# Devlog 2026-07-25-001: First real field test — two fixes from real feedback

> **Purpose:** Records development session 001 of 2026-07-25.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-002](../bugs.md), [TD-BETA-NOSE](../tech-debt.md), [F-011](../../05-planning/features/F-011-scan-and-identify.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-25 |
| **Session objective** | Respond to the owner's first real field test on the Mac/Xcode build — a scan bug and rough capture UX, reported after two days of real device testing since the 2026-07-23 migration session |
| **Time spent** | ~1.5h |
| **Overall project progress** | First real signal from an actual device in the field — exactly what the migration + AI deploy sessions were building toward |
| **Confidence level** | High on the code (analyze clean, 52/52 tests); the real proof is the owner's next round of field testing |

## Tasks completed

- **BUG-002** (S2, resolved): owner registered a dog, scanned it, got "Something went wrong." Checked Cloud Run logs directly instead of guessing — the service was working correctly, returning honest `422 NO_DOG_DETECTED`/`LOW_QUALITY` quality-gate rejections that `AiClient` treated as hard failures. Added `ScanOutcome.rejected` with reason-specific copy parsed from the api-spec.md error envelope; also added a bounded `503 WARMING_UP` retry and a one-shot `401` token refresh while in there, since both would have hit the same generic-error path untested
- Investigated a reported Google Sign-In crash ("app completely exits, no error"). Hypothesized `GIDClientID` was missing from `Info.plist` — checked the actual `firebase_auth` plugin source in the local pub cache and found `signInWithProvider` uses `FIROAuthProvider` (Firebase's own web-based OAuth), not the native `GIDSignIn` SDK, so that key is irrelevant. **Retracted the speculative fix rather than ship an unverified guess.** Deferred — needs an actual Xcode crash log to diagnose, which the owner will provide later
- Owner reported the scan camera was "too sensitive, picks up ANYTHING instantly" and the nose overlay "randomly lights up." Traced this to `SteadinessDetector`: auto-capture fired on frame-to-frame luminance stillness alone, with zero relation to whether a dog (or a wall, or a hand) was in frame — exactly matching the complaint. **Removed auto-capture entirely**: capture is now manual-only (tap to shoot); deleted `SteadinessDetector` and its test file as dead code
- Removed the overlay's "steadiness" glow/arc (`NoseOverlayPainter`) — it visually implied detection that never existed. The reticle is now a purely static aiming guide (nose outline + nostril/philtrum hints, no dynamic color/arc)
- Made the gallery-picker option more discoverable — it already existed (a bare icon button) but the owner didn't notice it; converted it to a labeled button ("Choose from gallery instead")
- `flutter analyze`: clean. `flutter test`: 52/52 passed (down from 59 — the 7 removed were `steadiness_detector_test.dart`'s, deleted along with the code they tested)

## Features progressed

- F-011: F011-T1 updated with the quality-gate rejection handling
- Scan camera (part of F-011/F-005's shared viewfinder): auto-capture removed, now manual-only

## Architecture changes

None to canonical docs.

## Files modified

- `app/lib/data/ai_client/ai_client.dart` (422/503/401 handling)
- `app/lib/data/scan/scan_result.dart` (`ScanOutcome.rejected`, `RejectionReason`)
- `app/lib/features/scan/presentation/scan_screen.dart` (rejection-reason copy)
- `app/lib/features/scan/presentation/nose_camera_view.dart` (manual-only capture, labeled gallery button)
- `app/lib/features/scan/presentation/nose_overlay.dart` (static overlay, no glow/arc)
- `app/lib/features/scan/application/steadiness_detector.dart` (deleted), `app/test/steadiness_detector_test.dart` (deleted)
- `app/lib/main.dart`, `app/pubspec.yaml`, `app/test/widget_test.dart` (from the earlier `idToken()`/`http` work, same commit chain)
- Docs: `docs/05-planning/features/F-011-scan-and-identify.md`, `docs/07-tracking/bugs.md`, `docs/07-tracking/tech-debt.md`

## Problems encountered → solutions

- **Problem:** "Something went wrong" gave zero diagnostic signal. → **Solution:** went straight to the Cloud Run logs (`gcloud logging read`) instead of guessing from the client side — found the real cause in under a minute, and it turned out the AI service was blameless.
- **Problem:** guessed `GIDClientID` was the Google Sign-In crash cause based on general pattern-matching. → **Solution:** checked the actual plugin source before committing to the fix, found the guess was wrong, and said so plainly instead of shipping unverified speculation. Cost: a few minutes of investigation. Benefit: didn't waste the owner's time rebuilding on the Mac for a fix that wouldn't have worked.
- **Problem:** the scan camera's "smart" auto-capture was actually just a stillness timer with no relationship to dogs, noses, or anything — but was designed and documented (TD-BETA-NOSE) as a deliberate placeholder for exactly this reason. → **Solution:** real field feedback confirmed the placeholder wasn't earning its complexity; removed it entirely rather than trying to tune the threshold, per the tech-debt row's own anticipated "keep as a pure framing guide" exit.

## Architectural decisions

- No ADR — these are bug fixes and a UX simplification within already-accepted feature scope, not new architectural commitments.

## Lessons learned

- When a user reports "it crashed" or "something's wrong" with no other detail, check server-side logs / plugin source *before* guessing client-side causes — both bugs this session were solved faster by checking ground truth (Cloud Run logs, actual plugin source) than they would have been by reasoning from memory.
- A tech-debt row that documents its own anticipated resolution paths (TD-BETA-NOSE said "wire to real detector, or keep as pure framing guide") pays off later — the decision was already made in principle before the field test forced the question.

## Technical debt

- **Created:** none
- **Resolved:** TD-BETA-NOSE (see tech-debt.md — moved to manual-only capture + static overlay)

## Current blockers

- Google Sign-In crash — still unresolved, needs the owner's actual Xcode crash log
- Everything else needed for `field-v1` collection is live: real AI client, honest scan messaging, and now a scan camera that does what it looks like it does

## Next recommended actions

1. Owner retests scanning on the Mac build with the manual-only capture and the new rejection messages
2. When ready, get the Xcode crash log for the Google Sign-In issue so it can be diagnosed properly instead of guessed at
3. Resume `field-v1` real-dog registration once the scan flow feels solid

## Open questions raised

- none
