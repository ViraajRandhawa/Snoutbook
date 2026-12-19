# AGENTS.md: rules for outside AI agents (GPT, Gemini, others)

You are a guest on this repo, here to fix bugs from the owner's test pass. Several Claude sessions also work here, run
by a manager session ("General") that owns merges, deploys and releases. Your job is small, reviewable PRs that break nothing.

## 1. What this is

Snoutbook gives community (street) dogs in India a page of their own: people add a dog with photos, and others scan a
dog to find it. The stack:
- `app/` Flutter app (iOS + Android), Riverpod, go_router. Features in `app/lib/features/<name>/`, shared code in `app/lib/core/`.
- `supabase/` Postgres schema, RLS, RPCs as migrations in `supabase/migrations/`, pgTAP tests. Backend since 2026-12 (ADR-0049).
  Firebase files at the root are read-only leftovers: never touch them.
- `ai-service/` Python FastAPI (detection, breed, embeddings, matching). Runs on the owner's Raspberry Pi with a Modal fallback.
- `site/` www.snoutbook.in (static, Vercel). `deploy/` and `.github/workflows/` are release machinery.
- `docs/` the single source of truth. Start with [CLAUDE.md](CLAUDE.md) (sync, reading order, hard rules: they apply to you
  too), then `docs/INDEX.md`. Bugs live in `docs/07-tracking/bugs.md`; the test pass is `docs/06-operations/full-test-pass.md`.

## 2. Never do these

1. Push to `main`, merge any PR, force-push, rebase a pushed branch, or delete branches.
2. Touch live systems: no SQL against the live Supabase project, no applying migrations, no deploys (Pi, Modal, Vercel),
   no running workflows by hand (`ios-testflight`, `android-release`, `db-push`, `berry-deploy`, `modal-*`, `site-deploy`).
3. Read, print, copy or commit secrets: keys, tokens, `.env`, `key.properties`, keystores, `.p8`, service keys,
   dart-define values. If a command would show one, don't run it.
4. Put any real person's email, name or data in code, tests, logs, PRs or commits. Use made-up test data.
5. Edit an existing migration file, an Accepted ADR, a devlog entry, `.github/workflows/`, `deploy/`, or the legal
   pages (`site/privacy.html`, `site/terms.html`, the privacy-policy docs).
6. Add, remove or upgrade a dependency without saying why in the PR, or bump the app version/build number.
7. Make claims in app text the product hasn't earned: recognition is unproven, so copy says the app *tries*
   (`docs/01-product/product-principles.md` § 5).
8. Fix more than the bug in front of you. Refactors, renames and "while I'm here" cleanups go in a note in the PR, not in the diff.

If the right fix needs any of the above (a new migration, a server change, a workflow change), write the fix as a PR
anyway, mark it **NEEDS GENERAL** in the title, and explain. A new migration is a new file with a newer timestamp, plus a pgTAP test.

## 3. How to fix one bug

1. `git fetch origin && git switch -c fix/BUG-<id>-<short-name> origin/main` (one bug per branch).
2. Add the bug's row to `docs/07-tracking/bugs.md` first if it isn't there (next free BUG number, severity S1–S4,
   format in `docs/00-meta/templates/template-bug.md`).
3. Read before you change: `git log --oneline -15 -- <file>` for every file you touch. Much of the Add-dog and camera code
   has been fixed many times (PRs #109 #124 #125 #137 #196); comments in the code say why. Don't undo an earlier fix.
4. Find the cause, not a workaround. Write a test that fails without your fix where one is possible (`app/test/`).
5. Smallest change that fixes it. Keep the PR under 300 lines.
6. In `app/`: `flutter analyze && flutter test`. In `ai-service/`: `ruff check . && ruff format --check . && mypy . && pytest` (same as CI; see `.github/workflows/ai-service.yml` for the exact mypy target). Both must pass.
7. Commit with Conventional Commits (`fix(register): …`), push the branch, open a PR to `main` with this body:
   ```
   Bug: BUG-<id> / test <ID from the test pass> — one line
   Cause: what was actually wrong, with file:line
   Fix: what changed and why this is enough
   Tests: what you added or ran
   Check on a phone: exact steps for the owner
   Risk: what else could this touch
   ```
8. CI must go green. The `deploy` check fails on every PR (no token): that one is expected. Then stop: General or the
   owner reviews and merges. Mark the bug's row "Fixed, awaiting device verification" in the same PR, never "Resolved".

## 4. Where things are

| Area | Files |
|---|---|
| Routes and the tab shell | `app/lib/core/router/app_router.dart`, `app/lib/features/shell/` |
| Add a dog | `app/lib/features/register/` (wizard, controller, photo upload queue), `app/lib/core/camera/dog_album_page.dart`, `dog_camera_page.dart` |
| Camera (shared) | `app/lib/core/camera/`: `camera_session.dart` (one controller, `CameraLock`, `CameraGateBinding`), `snout_camera.dart` (full camera UI) |
| Scan | `app/lib/features/scan/`, AI client in `app/lib/core/` |
| Dog page, edit, photos | `app/lib/features/dog_profile/` |
| Accounts, username, 18+ | `app/lib/features/auth/`, `username/`, `confirmations/`, `settings/` |
| Map, Near you, board | `app/lib/features/map/`, `near_you/`, `board/` |
| Database rules | `supabase/migrations/` (newest wins; read the latest one touching a table) |
| API contract | `docs/02-architecture/api-spec.md`; data model `docs/02-architecture/data-model.md` |

## 5. First bug: Add-dog camera goes blank (test C1–C3)

The owner opens Add dog and the camera is blank. Start here, and confirm with the owner's notes from C1–C3 (iPhone or
Android, whether Scan was open first, tile or full camera).
- Add dog can hold up to three camera users: the Scan tab's `SnoutCamera` (if the shell keeps Scan alive), the album's
  `LiveCameraTile` (its own `CameraSession`, medium preset), and the full `DogCameraPage` opened over the album.
- All starts and stops go through `CameraLock` in `camera_session.dart`, and each widget sets `wanted` through
  `CameraGateBinding`. Suspects: a session that never lets go (Scan kept alive, or the tile not releasing before the full
  camera starts), a start that runs after its widget stopped wanting it, or a lifecycle resume that doesn't restart.
- Reproduce the owner's order of screens, find which session holds the lens, and fix the release/start order. Add a test
  for the lock or gate order if you can.

## 6. If you're unsure

Stop and ask in the PR description rather than guess. A wrong fix to the add-dog or scan flow costs the owner a
TestFlight round.
