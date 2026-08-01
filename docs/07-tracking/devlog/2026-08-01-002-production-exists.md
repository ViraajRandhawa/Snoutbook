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
- Widened the Paw Pack room set to 13 and seeded it to **both** projects (neither had any)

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
- `tools/seed_chat_rooms.js` — room set 5 → 13, plus a `--rest` credential path

## Problems encountered → solutions

- **Problem:** Every interesting API on `pawid-app-prod2` refused with `UREQ_PROJECT_BILLING_NOT_FOUND` — Cloud Run, Artifact Registry, Cloud Build, Storage, and Identity Platform all at once. → **Solution:** The project had never been linked to a billing account. Asked rather than assumed, because it is the owner's money; linked to the same account dev uses once confirmed, and armed a budget alert in the same breath.

- **Problem:** `main.dart` **hard-wired `DefaultFirebaseOptions`**, so `--dart-define=ENV=prod` switched the AI service URL and nothing else. → **Solution:** `firebaseOptionsFor(env)`. This is the session's most consequential find: a signed App Store build would have looked completely correct and written every real user's dogs into `pawid-app-dev2`. It was invisible because the *seam* existed — `AppEnv.prod`, `isProd`, the resolver, all present and all reading as done.

- **Problem:** `Info.plist` carried only the **dev** Firebase app-id redirect scheme, and FirebaseAuth's `signInWithProvider` hits a native `fatalError()` when no scheme matches — the exact shape of [BUG-003](../bugs.md), invisible to the Dart console. → **Solution:** Registered both environments' schemes. Info.plist is baked at build time and cannot read `--dart-define`, so an env-selected scheme is impossible; an extra scheme is inert because iOS only dispatches the one the SDK calls back on.

- **Problem:** `gcloud billing budgets create ... --budget-amount=15USD` failed with a bare `INVALID_ARGUMENT` naming no field. → **Solution:** The billing account is denominated in **INR**. A budget must match the account's currency. Wrote it down in prod-setup.md because the error message gives you nothing to work from.

- **Problem:** `firebase deploy --only storage` refused with "Firebase Storage has not been set up… click Get Started", which reads like a console-only action. → **Solution:** `POST firebasestorage.googleapis.com/v1beta/projects/…/defaultBucket` is the API behind that button and works headless. Worth knowing generally: several Firebase "console-only" steps have an API, and the error text never mentions it.

- **Problem:** Seeding chat rooms was filed in this session's own owner-tasks.md as blocked on `gcloud auth application-default login` — an interactive browser flow. → **Solution:** It never needed ADC. The Firestore REST API accepts a plain `gcloud auth print-access-token`, which this machine already had, and `updateMask` gives the same merge semantics as an Admin SDK batch. Added `--rest` to the seeder and corrected the owner task in the same session it was written. Generalises: "needs ADC" is often "needs a token", and the two have very different costs.

- **Problem:** The release checklist requires "`breeds` seeded and spot-checked", and nothing seeds it. → **Solution:** Nothing should. [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) ships breed knowledge as a bundled asset read through `rootBundle`; the checklist line predates the ADR. Noted in prod-setup.md rather than "fixed" by writing a pointless seeder.

## Late addition — Paw Pack Chats

Asked mid-session how the chat rooms are set up. They are backend: a Firestore `chatRooms` collection, writable only by privileged code because [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) invariant 6 makes the room set a curated constant and `firestore.rules` denies every client write.

**Both projects had zero rooms.** `tools/seed_chat_rooms.js` had never been run anywhere — so Paw Pack Chats has been an empty screen in dev this whole time, not just missing on prod.

Widened the set 5 → 13 at the owner's request, tilted toward **category** rooms (street care, puppies, seniors, monsoon/summer, care & worries) over breed rooms. The reasoning is in the file: a category room draws from every dog in the neighbourhood while a breed room only fills where that breed lives, and in India that asymmetry is severe. The seeder's old note — "five rooms with people in them beat thirty empty ones" — is kept in the file rather than deleted, because ADR-0018's revisit trigger (c) is *rooms sit empty → delete the feature*, and room count is the first lever to pull before drawing any conclusion about the feature itself.

Every `breedId` used is checked against `breed_knowledge.json`; emoji are restricted to pre-Unicode-9 codepoints after the 🦴-renders-as-tofu incident.

## The first real prod incident, same day

The owner registered a dog on prod and every scan returned "Something went wrong".

**Diagnosis, from three facts rather than a guess:** the dog was in prod Firestore with all 5 photos in Storage; *neither* AI service — prod or dev — had logged a single request; and no photo document carried `indexed` or `embeddingVersion`. Only a client that reached no service at all produces that combination.

`AI_BASE_URL` had no default, and `ENV` had been given power over the Firebase project earlier the same day. So `ENV=prod` with no `AI_BASE_URL` produced a **half-switched environment** — real writes to prod, an AI client with an empty base URL. Filed [BUG-033](../bugs.md), S1, fixed with `defaultAiBaseUrlFor(env)`.

Verified against the deployed service rather than reasoned: minted an anonymous prod ID token from the Identity Toolkit REST API, pushed one of the dog's own photos through `/v1/analyze`, and got `dogConfidence 0.9939`, a real breed distribution, and `band: low` with no candidates. Every part correct — the empty candidate list being the *downstream* half of the same bug.

`app_env_test.dart` had asserted `expect(config.aiBaseUrl, isEmpty)`. **The test was pinning the bug as the specification.** That is the second time in one day a check existed and asserted the wrong thing (`AppEnv.prod` had a test too).

**Recovery hit [BUG-034](../bugs.md):** the dog had also been de-attributed (`registeredBy: ''`), and the backfill refused all 3 photos with `NotFound: No such dog` while successfully refreshing her breed — which is what proved the store connection was fine and the registrant check was the blocker. Never-indexed *plus* de-attributed is unreachable by every repair path; each half is correct on its own. An Admin-SDK re-attribution was proposed, declined in favour of re-registering, and the finding filed rather than patched — the obvious fixes each re-open something worse.

How the dog came to be de-attributed was **not** established. The best-fitting shape is a partial account deletion: F-014 de-attributes dogs before it touches messages, and the messages step needs a collection-group rule that was missing at the time. Recorded as a hypothesis, not a conclusion.

## Architectural decisions

Five decision-log rows: prod exists and `ENV` selects it; BUG-032 ships open by owner decision; both redirect schemes live in `Info.plist` together; the room set widened 5 → 13 tilted toward categories; privileged Firestore seeding runs over REST. No ADR — none of these changes an architecture, and the one that would (BUG-010's shared index) is still unwritten. The room-set change stays *inside* ADR-0018 rather than amending it: invariant 6 makes the set a curated constant, and curating it is exactly what happened.

## Lessons learned

- **A seam that exists reads as a seam that works.** `AppEnv.prod` had a resolver, an `isProd` getter, a doc comment and a test — everything except a consumer. Four sessions of store-readiness review looked straight past it. The check that would have caught it is the one now in `env_firebase_selection_test.dart`: assert on the *resolved value*, not on the existence of the mechanism.
- **Ask about money, don't infer authorization from a broad instruction.** "Set up prod as much as you can" plausibly covers linking a billing account. It was still the right call to stop and ask, and it cost one turn.
- **"Needs interactive credentials" deserves one attempt at disproof before it goes in a blocker list.** Chat-room seeding was written into owner-tasks.md as ADC-blocked and disproved twenty minutes later by trying the REST API with a token the machine already had. The failure mode is filing owner work that isn't owner work — which is worse than the reverse, because the owner has no way to check.
- **A test that asserts the current behaviour is not the same as a test that asserts the intended one.** `app_env_test.dart` pinned `aiBaseUrl` as empty and `env_firebase_selection_test.dart` did not exist; both gaps shipped a defect to the owner within hours of each other. When writing a config test, ask what the value should be *in production*, not what it happens to be under `flutter test`.
- **Three cheap facts beat one plausible theory.** "Scanning is broken" invites debugging the scanner. Checking the service logs, the dog document, and the photo flags took two minutes and pointed at config instead — the pipeline was never touched.
- **A feature can be shipped, tested, documented and still never turned on.** Paw Pack Chats had zero rooms in *dev*, through every session that reviewed it. Nothing asserts on seeded data, so nothing failed.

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
