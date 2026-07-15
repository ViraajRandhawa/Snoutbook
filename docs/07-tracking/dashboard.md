# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-15-001](devlog/2026-07-15-001-paw-pack-chats-cozy-ui.md)*

## Where we are

| | |
|---|---|
| **Phase** | M0 all but complete; beta slice **reshaped by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)** — community dog directory removed, Paw Pack Chats added, app redesigned cozy |
| **Active milestone** | [M0 Foundation](../05-planning/milestones/M0-foundation.md) — Dev OS + F-001 (T1, T3, T4, T5) done; T2 partial (env-switch seam + dev Firebase wired, prod/flavors deferred); ADR-0016 resolved |
| **Active features** | [F-001](../05-planning/features/F-001-project-scaffolding.md) — T1/T3/T4/T5 done, T2/T6 partial · **[F-015 Paw Pack Chats](../05-planning/features/F-015-paw-pack-chats.md)** — T1–T7 built, **dark** pending T8 |
| **Milestones done** | 0 / 6 |
| **This week's focus** | **Enable Anonymous auth in the console** (one click — the app is dark without it); seed chat rooms; emulator-test the chat rules ([TD-CHAT-RULES](tech-debt.md)); build on a Mac (iOS) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) — two found and fixed in-session (report-sheet overflow; invisible sign-in failure) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — installed. `app` gates green (`flutter analyze` clean + **27 tests**: widget + env + chat + steadiness + auth-failure); **web build green** (`app/build/web`); `ai-service` (ruff/mypy/pytest) gates green. Firebase deps pinned to 2024 gen ([TD-BETA-DEPS](tech-debt.md)). `gh` (ViraajRandhawa) + `firebase` (viraajrandhawa27@gmail.com) **logged in**. Note: `flutter`/`dart` live at `~/scoop/apps/flutter/3.44.6/bin/` and are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety — note beta scan is a **labelled mock** ([TD-BETA-AI](tech-debt.md)), no real matching yet |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier; nothing else deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- 🔴 **THE APP IS DARK UNTIL ONE CONSOLE CLICK.** `main.dart` now uses `FirebaseAuthRepository` (chat is UGC — messages must be attributable, so a fake identity can't back it). Anonymous sign-in is **not enabled** on `pawid-app-dev`, so sign-in fails and *nothing past the sign-in screen is reachable* — register, scan, and chat included. Verified against the live backend: `accounts:signUp` → 400 `CONFIGURATION_NOT_FOUND` (Identity Platform never initialized). The app now says this on screen with a retry. **Fix:** console → `pawid-app-dev` → Authentication → **Get started** → Sign-in method → Anonymous → Enable ([TD-BETA-AUTH](tech-debt.md), F015-T8).
- **Chat rules are reasoned, not emulator-tested** ([TD-CHAT-RULES](tech-debt.md), S1). A rules bug on a UGC surface is a privacy incident, not a bug. No tester should touch chat before F015-T9.
- **iOS build needs a Mac.** The beta is iOS-ready (Firebase iOS config, camera Info.plist keys, iOS 13 target) but a `.ipa`/device run can only be produced on macOS (ADR-0017). Verified via the web build + a working Android `app-debug.apk` instead.

## Next 3 actions

1. **Enable Anonymous auth in the console** (one click) — unblocks the whole app; then `node tools/seed_chat_rooms.js` and verify chat end-to-end (post → delete → report → block).
2. **Emulator-test the chat rules** ([TD-CHAT-RULES](tech-debt.md)) — F015-T9. Reasoned ≠ verified; AC3 (reports unreadable at every uid) and AC5 (`authorId == uid`) are the two that must not be wrong.
3. **Decide the M1 boundary** — how much of the demo's register code (`lib/data/dogs`, `lib/features/register|my_dogs|dog_profile`) is promoted into the real M1 registration feature vs. rewritten (photos → Storage per [TD-BETA-PHOTO](tech-debt.md)).

## Standing reminders

- **Remote is live:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is seeded; work lands via PRs (env-switch = PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)). R-007 (total-loss) cleared. Never push feature work straight to `main`.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
