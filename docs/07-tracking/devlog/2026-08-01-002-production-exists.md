# Devlog 2026-08-01-002: Production exists

> **Purpose:** Records development session 002 of 2026-08-01.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [prod-setup.md](../../06-operations/store-submission/prod-setup.md) · [owner-tasks.md](../../06-operations/store-submission/owner-tasks.md) · [App Store Runbook](../../06-operations/store-submission/app-store-runbook.md)

| Field | Value |
|---|---|
| **Date** | 2026-08-01 |
| **Session objective** | Build the production backend as far as credentials allow, and write the documentation so that "let's publish now" next session needs no re-derivation |
| **Time spent** | ~2h |
| **Overall project progress** | Prod environment complete; store submission down to four human tasks |
| **Confidence level** | High — every claim below was verified against the running system, not inferred |

## Tasks completed

- Provisioned `pawid-app-prod2` end to end (see [prod-setup.md](../../06-operations/store-submission/prod-setup.md) for the command-level record)
- Deployed the prod AI service; verified health **and** auth enforcement
- Wrote `firebase_options_prod.dart` and wired the `AppEnv.prod` seam that had been empty since F001-T2
- Added the prod Google-redirect URL scheme to `Info.plist`
- Wrote [owner-tasks.md](../../06-operations/store-submission/owner-tasks.md) and [prod-setup.md](../../06-operations/store-submission/prod-setup.md); rewrote the runbook's Phase 0/1
- Armed a ₹1,300/month budget alert on the prod project

## Features progressed

- F-001 environment switch: **the ENV define now actually switches environments.** F001-T2 had shipped the enum, the resolver and the AI-service URL, and left the Firebase half unimplemented.

## Architecture changes

None to the canonical docs. `firebaseOptionsFor(AppEnv)` in `core/env/app_env.dart` is the new seam; `main.dart` no longer names a Firebase project.

## Files modified

- `app/lib/firebase_options_prod.dart` (new), `app/lib/core/env/app_env.dart`, `app/lib/main.dart`
- `app/test/env_firebase_selection_test.dart` (new — 4 tests, suite 116 → 120)
- `app/ios/Runner/Info.plist` — prod redirect scheme
- `docs/06-operations/store-submission/{owner-tasks,prod-setup}.md` (new), `{README,app-store-runbook}.md`
- `docs/07-tracking/{bugs,decision-log,dashboard}.md`

## Problems encountered → solutions

- **Problem:** Every interesting API on `pawid-app-prod2` refused with `UREQ_PROJECT_BILLING_NOT_FOUND` — Cloud Run, Artifact Registry, Cloud Build, Storage, and Identity Platform all at once. → **Solution:** The project had never been linked to a billing account. Asked rather than assumed, because it is the owner's money; linked to the same account dev uses once confirmed, and armed a budget alert in the same breath.

- **Problem:** `main.dart` **hard-wired `DefaultFirebaseOptions`**, so `--dart-define=ENV=prod` switched the AI service URL and nothing else. → **Solution:** `firebaseOptionsFor(env)`. This is the session's most consequential find: a signed App Store build would have looked completely correct and written every real user's dogs into `pawid-app-dev2`. It was invisible because the *seam* existed — `AppEnv.prod`, `isProd`, the resolver, all present and all reading as done.

- **Problem:** `Info.plist` carried only the **dev** Firebase app-id redirect scheme, and FirebaseAuth's `signInWithProvider` hits a native `fatalError()` when no scheme matches — the exact shape of [BUG-003](../bugs.md), invisible to the Dart console. → **Solution:** Registered both environments' schemes. Info.plist is baked at build time and cannot read `--dart-define`, so an env-selected scheme is impossible; an extra scheme is inert because iOS only dispatches the one the SDK calls back on.

- **Problem:** `gcloud billing budgets create ... --budget-amount=15USD` failed with a bare `INVALID_ARGUMENT` naming no field. → **Solution:** The billing account is denominated in **INR**. A budget must match the account's currency. Wrote it down in prod-setup.md because the error message gives you nothing to work from.

- **Problem:** `firebase deploy --only storage` refused with "Firebase Storage has not been set up… click Get Started", which reads like a console-only action. → **Solution:** `POST firebasestorage.googleapis.com/v1beta/projects/…/defaultBucket` is the API behind that button and works headless. Worth knowing generally: several Firebase "console-only" steps have an API, and the error text never mentions it.

- **Problem:** The release checklist requires "`breeds` seeded and spot-checked", and nothing seeds it. → **Solution:** Nothing should. [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) ships breed knowledge as a bundled asset read through `rootBundle`; the checklist line predates the ADR. Noted in prod-setup.md rather than "fixed" by writing a pointless seeder.

## Architectural decisions

Three decision-log rows: prod exists and `ENV` selects it; BUG-032 ships open by owner decision; both redirect schemes live in `Info.plist` together. No ADR — none of these changes an architecture, and the one that would (BUG-010's shared index) is still unwritten.

## Lessons learned

- **A seam that exists reads as a seam that works.** `AppEnv.prod` had a resolver, an `isProd` getter, a doc comment and a test — everything except a consumer. Four sessions of store-readiness review looked straight past it. The check that would have caught it is the one now in `env_firebase_selection_test.dart`: assert on the *resolved value*, not on the existence of the mechanism.
- **Ask about money, don't infer authorization from a broad instruction.** "Set up prod as much as you can" plausibly covers linking a billing account. It was still the right call to stop and ask, and it cost one turn.

## Technical debt

- **Created:** none
- **Resolved:** the F001-T2 remainder — the Firebase half of the env switch, open since 2026-07-13

## Current blockers

All four are human and all are in [owner-tasks.md](../../06-operations/store-submission/owner-tasks.md) with the reason each cannot be automated: the Apple Developer Program membership, application-default credentials on this Mac, the Google Sign-In provider on prod, and publishing the privacy policy.

Nothing is blocked on engineering.

## Next recommended actions

1. **Owner: buy the Apple Developer Program membership.** Still the only item with a multi-day queue.
2. **Owner: `gcloud auth application-default login`** — one command, and it unblocks seeding prod chat rooms, which a session can then do in seconds.
3. **Verify account deletion against prod** ([F014-T4](../../05-planning/features/F-014-account-management.md)) on a real throwaway account. Prod now exists to run it against, and it is the most-cited App Review rejection for apps with sign-in.

## Open questions raised

None new. [Q-002](../open-questions.md) is unchanged and still gates the first upload.
