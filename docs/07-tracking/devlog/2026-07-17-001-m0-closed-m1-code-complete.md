# Devlog 2026-07-17-001: M0 closed (v0.0.1); M1's entire code scope built

> **Purpose:** Records development session 001 of 2026-07-17.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [M0](../../05-planning/milestones/M0-foundation.md) · [M1](../../05-planning/milestones/M1-registration.md) · F-001…F-006, F-015

| Field | Value |
|---|---|
| **Date** | 2026-07-17 |
| **Session objective** | Owner request: review whatever's left in M0 and M1 and complete it all in this session |
| **Time spent** | ~1 long AI session (fresh Linux agent container) |
| **Overall project progress** | **M0 done (1/6, tag `v0.0.1`)**; M1 code scope 100% — field/device/console items remain before `v0.1.0` |
| **Confidence level** | High in the code (59 app tests + 75 rules checks + web build, all green); Medium in live behavior until the updated rules are deployed and the new flows run on a real device |

## Tasks completed

- F001-T6 — onboarding walked end-to-end on a fresh Linux container; `.env.example` project-id fix; new Linux snag table
- F002-T1…T6 — full accounts & auth implementation (email/password, Google plumbing, guest path, `users/{uid}` lifecycle, S-01/S-02/S-03, first-run hint, tests)
- F003-T1…T8 — the registration wizard, end to end, with atomic batch completion and the inert duplicate-guard hook
- F004-T1/T2/T5 (+T3 partial) — the one image pipeline: 1280 px/q80/EXIF-stripped in pure Dart, privacy test in the gates; photo docs land inline pending Storage
- F005-T1…T4 — nose step (tips, zoomed review, ≤3 shots), skip-with-warning, profile nudge + re-capture
- F006-T1…T6 — profile: photo-doc gallery, identity line, avoid banner, registrant edit sheet/add-photo/nose nudge, designed not-found, attribution fallback
- F015-T9 — hermetic emulator rules suite; TD-CHAT-RULES repaid
- M1 milestone-level — rules v1 for the whole access table (written + emulator-tested; **not yet deployed**); visual identity recorded in screens.md

## Features progressed

- F-001: Active → **Done** · F-002/F-003/F-004/F-005/F-006: Planned → **Active (code complete)** · F-015: T9 closed, only T10 (field) open

## Architecture changes

- `firestore.rules` extended to the full M1 access table: dogs create/update validation (vocab, lengths, registrant-only, `breedEstimate` tamper-proofing), `photos` subcollection (`getAfter` for in-batch creates; `inlineData` xor `storagePath`), users shape checks, scans owner-only, breeds read-only, chat room-exists check. **Deploy pending — see blockers.**
- data-model.md annotated with M1 reality: flat `areaLabel` (no geohash at registration), `inlineData` on photo docs until Storage exists
- testing-strategy.md / security.md now point at the implemented rules suite

## Files modified

- `app/lib/`: `data/auth/*` (F-002 interface + Firebase impl), `data/users/user_repository.dart` (new), `data/dogs/*` (Dog/DogPhotoDoc models, batch repository), `core/images/image_pipeline.dart` (new), `core/widgets/choice_field.dart` (new), `features/auth/*` (controller + S-02/S-03), `features/register/*` (wizard), `features/dog_profile/*` (profile + identity line), `features/home` (hint), router
- `app/test/`: `widget_test` (rewritten for F-002), `auth_controller_test`, `register_wizard_test`, `dog_profile_test`, `core/images/image_pipeline_test` (all new)
- `firestore.rules`, `firebase.json` (emulator config), `tools/rules_suite.js` (new), `tools/package.json` (`test:rules` gate)
- docs: feature specs F-001…F-006/F-015, M0/M1, roadmap, dashboard, tech-debt, decision-log, data-model, security, testing-strategy, screens (visual identity), onboarding (Linux snags)

## Problems encountered → solutions

- **Fresh container had no Flutter/Firebase toolchain** → installed Flutter 3.44.6 (Linux tarball; `git safe.directory` snag recorded), firebase-tools as a `tools/` devDependency; all gates re-established from zero — which is itself F001-T6 evidence.
- **`package:image`'s string-keyed EXIF setter silently drops GPS tags** (only image-IFD names map) → test fixture writes explicit `IfdValue`s; pipeline clears `exif` wholesale before encode, so the assertion tests the real guarantee.
- **Widget-test viewport (800×600) hid lazily-built ListView content** → phone-tall `tester.view.physicalSize` helpers; recorded pattern in tests.
- **No Firebase credentials in the container** → live actions (rules deploy, provider enablement) are owner actions; everything hermetic was done instead.

## Architectural decisions

Seven decision-log lines (2026-07-17): M0 closed by equivalence + `v0.0.1`; hermetic rules suite as the gate; atomic wizard batch; pure-Dart normalization; guest path retained + Google via `signInWithProvider`; areaLabel-only in M1; photo minimum of 1.

## Lessons learned

- Batch-atomic completion turned F-003's scariest AC (no partial public state) into a non-problem — pick storage shapes that make invariants structural.
- The emulator suite found nothing the live probe hadn't — but it now runs in seconds, offline, on every rules change; that's what regression cover is.

## Technical debt

- **Created:** none
- **Resolved:** TD-CHAT-RULES (emulator suite). TD-BETA-PHOTO narrowed (photo docs now schema-shaped; only the Storage bucket itself remains)

## Current blockers

- **Updated `firestore.rules` are not deployed** — the new wizard's photo docs and profile edits will be **denied by the live rules** until the owner runs `firebase deploy --only firestore:rules` (then re-run `node tools/probe_chat_rules.js` as a smoke check). This is the one thing standing between the new code and the live backend.
- Email/Password + Google providers not enabled in the console (F-002 live paths; guest still works).
- Physical-device verification (iPhone via Mac — ADR-0017; or any Android device) for camera permissions, wizard-on-device, and F-002 ACs.
- Field work: 5+ real dog registrations (`field-v1` seed), F005-T5 nose attempts, F015-T10.

## Next recommended actions

1. **Deploy the rules** (`firebase deploy --only firestore:rules` on `pawid-app-dev`), then probe live; enable Email/Password (+ Google when console OAuth is set up).
2. **Rebuild the APK from this branch** and run the new wizard on a real dog — that single walk covers F003 AC1, F005-T5's first data point, and the M1 dogfooding item.
3. Merge `claude/m0-m1-completion-x62rt1` → `main` after review (PR), keeping the single-branch discipline.

## Open questions raised

- none
