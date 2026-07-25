# Devlog 2026-07-23-003: Push to main + scan flow wired to real AI

> **Purpose:** Records development session 003 of 2026-07-23.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-011](../../05-planning/features/F-011-scan-and-identify.md), [TD-BETA-AI](../tech-debt.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-23 |
| **Session objective** | Push all migration/deploy work to `main`, then prepare for field validation on a Mac/Xcode build — discovered and fixed the scan flow never actually called the AI service |
| **Time spent** | ~1h |
| **Overall project progress** | F-011 moves from not-started to Active (minimal T1 slice); `field-v1` collection is now genuinely unblocked end-to-end |
| **Confidence level** | High on the code (analyze clean, 59/59 tests pass); unverified on-device — no Mac/iOS access from this session, so the real proof is the owner's field test |

## Tasks completed

- Confirmed only `main` exists locally and on the remote (no branch cleanup needed — it already was single-branch); committed and pushed all of sessions 001/002's work in one consolidated commit (`4fe80fd`)
- Spot-checked the diff before committing (regenerated Firebase config files contain only public client config, no secrets)
- While reviewing the field-validation plan, found that `ScanController.analyze()` took no photo argument at all — the scan screen displayed the captured photo but discarded it, and `MockRecognitionService` just picked a random registered dog with a fabricated score. Flagged this to the owner before proceeding, since field-testing against this would have produced meaningless data while looking like a live AI test
- Built a minimal slice of F-011 (deliberately not the full feature — see decision-log) to fix this:
  - Added `AuthRepository.idToken()` (real Firebase ID token in `FirebaseAuthRepository`; fixed fake in `FakeAuthRepository`/`_FailingAuthRepository`)
  - Promoted `http` from a transitive to a direct dependency (`pubspec.yaml` + `dependencies.md` row)
  - Built `AiClient` (`app/lib/data/ai_client/ai_client.dart`): multipart `POST /v1/analyze` with the Firebase ID token and photo, mapping `match.band`/`match.candidates` onto `ScanResult` per the api-spec contract
  - Deleted `MockRecognitionService` (per its own documented migration plan) and its provider; `ScanController.analyze()` now takes the photo bytes and calls `AiClient` through `aiClientProvider`
  - Updated the scan screen's banner and match-percentage copy from "demo/simulated" to "real AI, unvalidated" (TD-003 still applies)
  - Removed the dead `ScanResult.isMock` getter (was hardcoded `true`, unused anywhere)
- `flutter analyze`: clean (fixed 3 `prefer_initializing_formals` infos by switching `AiClient`'s constructor to positional initializing formals, matching `FirebaseAuthRepository`'s existing style)
- `flutter test`: 59/59 passed

## Features progressed

- F-011 Scan & Identify: **Planned → Active**, F011-T1 partial (real call wired; `WARMING_UP` retry, `AppError` mapping, and a dedicated test suite for the client are still open)

## Architecture changes

None to canonical docs beyond `dependencies.md` gaining the `http` row — no new architectural decision, just F-011's already-planned AI client arriving early and partially.

## Files modified

- `app/lib/data/ai_client/ai_client.dart` (new), `mock_recognition_service.dart` (deleted)
- `app/lib/data/auth/auth_repository.dart`, `firebase_auth_repository.dart` (idToken())
- `app/lib/features/scan/application/scan_controller.dart`, `presentation/scan_screen.dart`
- `app/lib/data/scan/scan_result.dart` (removed dead `isMock`)
- `app/lib/main.dart` (stale `pawid-app-dev` comment reference fixed to `pawid-app-dev2`)
- `app/test/widget_test.dart` (`_FailingAuthRepository.idToken()`)
- `app/pubspec.yaml`, `app/pubspec.lock`
- Docs: `docs/04-engineering/dependencies.md`, `docs/05-planning/features/F-011-scan-and-identify.md`, `docs/07-tracking/tech-debt.md`, `docs/07-tracking/decision-log.md`, `docs/07-tracking/dashboard.md`

## Problems encountered → solutions

- **Problem:** the scan flow's entire recognition path was fake — not "stubbed but exercising the network," genuinely a client-side random number generator that never touched the photo. This would have made a field trip to test the embedder produce zero real signal. → **Solution:** stopped, explained the gap plainly, got explicit confirmation to build the real wiring before proceeding, then built the minimal slice needed (not the full F-011 feature, which is much larger in scope — MID lineup, scan records, duplicate-guard, tests).
- **Problem:** `AiClient`'s constructor used named parameters with private-field initializing formals (`this._httpClient` as a named param), which is syntactically confusing — a private-named parameter is technically legal within the same library but produces an ugly, unconventional call site. → **Solution:** switched to positional initializing formals (`AiClient(this._httpClient, this._envConfig, this._authRepository)`), matching the existing `FirebaseAuthRepository(this._auth)` convention in this codebase.

## Architectural decisions

- Decision-log: scoped F-011 to a minimal validation slice rather than the full feature — see link above
- No ADR — this is a sequencing choice within an already-accepted feature, not a new architectural commitment

## Lessons learned

- Before treating "the app builds and runs" as equivalent to "the app is ready for a field test of the AI," trace the actual call path from UI to network. A working UI with a mocked backend looks identical to a working real integration from the outside.

## Technical debt

- **Created:** none
- **Resolved:** TD-BETA-AI (see tech-debt.md Repaid table — though narrowly: only the mock-vs-real gap, not the rest of F-011's scope)

## Current blockers

- None for starting `field-v1` collection — code, infra, and the scan flow are all real and wired
- F-011 itself is still far from feature-complete (see dashboard top blockers) — expected, not a surprise

## Next recommended actions

1. Build the iOS app on the Mac (`flutter run --dart-define=ENV=dev --dart-define=AI_BASE_URL=https://pawid-ai-dev-176910634345.asia-south1.run.app`) and confirm sign-in → register → scan actually round-trips against the real deployed service on a physical device
2. Register real street dogs to start `field-v1`
3. Once there's enough field data, run the M2 bake-off and revisit whether the rest of F-011 (candidate lineup, scan records, duplicate-guard) is worth building yet

## Open questions raised

- none
