# Devlog Index

> **Purpose:** Reverse-chronological index of every development session; the entries are the project's permanent history.
> **Class:** Derived · **Status:** Active
> **Up:** [Index](../../INDEX.md) · **Related:** [Devlog template](../../00-meta/templates/template-devlog.md) · [Session Workflow](../../00-meta/session-workflow.md)

One entry per session, no exceptions (failed sessions especially). Entries are Permanent-class: append-only once the session ends. New entry: copy the [template](../../00-meta/templates/template-devlog.md), name it `YYYY-MM-DD-NNN-slug.md` (NNN restarts at 001 daily), add a row here.

| Date | # | Session | Objective in one line |
|---|---|---|---|
| 2026-07-27 | 001 | [No dead-end scans, recovering a lost session, and the Storage-rules root cause](2026-07-27-001-no-dead-end-scans-recovery-storage-rules.md) | Remove "No match found" so a scan always ends on a dog (ADR-0020, deployed) — a failed deploy exposed a day of work living only inside a container image, recovered and integrated; TD-STORAGE-RULES root-caused to a missing IAM grant and downgraded S1 → S3 |
| 2026-07-26 | 001 | [Embedder geometry fix, measured thresholds, geotagging](2026-07-26-001-embedder-geometry-banding-geotagging.md) | Make a scan recognise a dog from a *different* photo than the one it was registered with — root-caused to a pose-dependent centre-crop plus a never-measured 0.80 threshold, both fixed and measured on real photos; add coarse geotagging as a ranking signal (ADR-0019, `dinov2-s-v2`, deployed) |
| 2026-07-25 | 002 | [Five real-device bugs, ending in the first verified end-to-end scan match](2026-07-25-002-blur-gate-and-google-signin-fixes.md) | Fix the blur gate (BUG-004) and Google Sign-In crash (BUG-003), then keep field-testing into three more bugs (BUG-005/006/007) blocking any scan from ever matching — ends with a verified real register→index→scan loop, one security gap (TD-STORAGE-RULES) knowingly left open |
| 2026-07-25 | 001 | [First real field test — two fixes from real feedback](2026-07-25-001-field-test-fixes.md) | Fix a scan-messaging bug (BUG-002) and overhaul the capture UX to manual-only, based on the owner's first real Mac/Xcode field test |
| 2026-07-23 | 003 | [Push to main + scan flow wired to real AI](2026-07-23-003-scan-real-ai-wiring.md) | Push all migration/deploy work to `main`; discover and fix the scan flow never actually calling the AI service, before the owner field-tests it |
| 2026-07-23 | 002 | [AI service deployed to Cloud Run](2026-07-23-002-ai-service-cloud-run-deploy.md) | Finish what session 001 left open: enable Auth providers, deploy the AI service to Cloud Run for real, and verify it actually works end-to-end |
| 2026-07-23 | 001 | [GCP/Firebase account migration](2026-07-23-001-gcp-account-migration.md) | Move all GCP/Firebase infrastructure to a new Google account (`pawid-app-dev2`/`pawid-app-prod2`) and get the repo pointed at the new projects |
| 2026-07-19 | 001 | [Merge M2 AI pipeline into main](2026-07-19-001-merge-m2-ai-pipeline.md) | Reconcile `feat/M2-ai-pipeline` (real F-007/008/009/010) onto `main`'s F-007 shell, keeping the pipeline branch's superset architecture; delete the branch |
| 2026-07-18 | 001 | [F-007 AI-service shell](2026-07-18-001-f007-service-shell.md) | M1's remainder is owner/field/device work, so build the next code frontier — M2's F-007 shell: all `/v1` routes + spec-exact models, token auth, error envelope + JSON logging, lazy Firebase admin layer, Dockerfile, 47 tests |
| 2026-07-17 | 001 | [M0 closed (v0.0.1); M1 code complete](2026-07-17-001-m0-closed-m1-code-complete.md) | Review whatever's left in M0 and M1 and complete it all: F-002 auth, wizard (F-003/4/5), profile (F-006), rules v1 + emulator suite |
| 2026-07-17 | 002 | [M2 AI pipeline built and verified on real models](2026-07-17-002-m2-ai-pipeline.md) | Build the whole CV pipeline (F-007/008/009/010) behind the API contract; verify detect→embed→breed→search→band end-to-end on real models; flag the bake-off + deploy as owner-blocked |
| 2026-07-16 | 001 | [Single-branch main, app live, beta-ready](2026-07-16-001-merge-cleanup-beta-ready.md) | Land F-015 in `main` (verified first), delete every other branch/worktree; verify the now-live app end-to-end; build the release APK + tester guide |
| 2026-07-15 | 001 | [Paw Pack Chats, cozy redesign, nose-alignment scan](2026-07-15-001-paw-pack-chats-cozy-ui.md) | Replace the community directory with breed chat rooms (ADR-0018, scope change on the record); redesign cozy; add a nose-alignment viewfinder |
| 2026-07-14 | 001 | [Beta vertical-slice demo](2026-07-14-001-beta-vertical-slice.md) | Finish Firebase wiring; build a showable register → community → mock-scan slice, iOS-ready |
| 2026-07-13 | 004 | [F001-T2 env/flavor switch seam](2026-07-13-004-env-switch-seam.md) | Build the Firebase-free half of F001-T2 (the `--dart-define=ENV` switch); flag the owner logins as the real unblock |
| 2026-07-13 | 003 | [Auth-gate skeleton + ADR-0016 confirmed](2026-07-13-003-auth-gate-adr0016.md) | Build the F001-T3 Riverpod + go_router auth gate; confirm ADR-0016 (Q-001) |
| 2026-07-13 | 002 | [Scaffolding + iOS-first pivot](2026-07-13-002-scaffolding-and-ios-pivot.md) | Install the toolchain, build the F-001 walking skeleton, pivot docs to iOS-first testing |
| 2026-07-13 | 001 | [Development OS established](2026-07-13-001-development-os-established.md) | Design and build the complete PawID Development Operating System |
