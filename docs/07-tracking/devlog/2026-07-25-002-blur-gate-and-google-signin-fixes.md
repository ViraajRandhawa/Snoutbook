# Devlog 2026-07-25-002: Five real-device bugs, root-caused from evidence, ending in the first verified end-to-end scan match

> **Purpose:** Records development session 002 of 2026-07-25 (ran past midnight into 2026-07-26 — logged under the day it started, one continuous field-testing session).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-003](../bugs.md)–[BUG-007](../bugs.md), [F-011](../../05-planning/features/F-011-scan-and-identify.md), [TD-STORAGE-RULES](../tech-debt.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-25 |
| **Session objective** | Continue field testing on the Mac/Xcode build: fix the scan camera rejecting sharp photos as blurry, and finally root-cause the Google Sign-In crash left open by session 001. (Grew, via continued live field testing, into finding and fixing three more bugs down the same chain — see Addenda 1-3.) |
| **Time spent** | ~7h (long continuous field-testing session) |
| **Overall project progress** | First time this project has ever verified a real register → index → scan loop end-to-end on a device, landing on a correct `high`-band self-match. One real security gap (TD-STORAGE-RULES) knowingly left open, clearly flagged, not silently shipped |
| **Confidence level** | High on all five bugs — each was diagnosed from direct evidence (crash logs, live Cloud Run logs, real photos run through the actual code, a real self-match score before/after). Low confidence on TD-STORAGE-RULES's root cause — narrowed but not found |

## Tasks completed

- **BUG-004** (S1, resolved): the AI service's quality gate rejected genuinely sharp, in-focus photos as "too blurry." Rather than guess at a new threshold, replicated the app's exact `normalizeImage` pipeline (`app/lib/core/images/image_pipeline.dart`: 1280px longest edge, JPEG q80) followed by the gate's exact `_laplacian_variance` formula (`ai-service/app/pipeline/gate.py`), and ran both against a real photograph (a macOS system wallpaper — legitimate, non-personal, genuinely sharp). Result: normalized sharpness 0.017 against a gate floor of 0.30 — rejected by ~18x. Root cause: `sharpness_var_full_scale` (500.0) had only ever been validated against `tests/conftest.py`'s white-noise fixture, whose Laplacian variance (~48,500) is roughly two orders of magnitude above any real photo's, since i.i.d. random pixels have no spatial correlation. The test suite stayed green while the gate rejected virtually all real-world photos. Lowered `gate_min_sharpness` to 0.15 and `sharpness_var_full_scale` to 20.0, calibrated from measured sharp (~8-15) vs. deliberately Gaussian-blurred (~2) variance on real photo content. Added `test_gate_realistic_sharp_photo_passes`/`test_gate_realistic_blurred_photo_still_rejected` in `test_gate.py` using a new spatially-correlated synthetic fixture (`_natural()`) so this bug class can't hide behind white-noise-only fixtures again.
- **BUG-003** (S1, resolved): the Google Sign-In crash left open by session 001 (no error visible, hard exit). The owner had the iPhone 12 connected via Xcode, so instead of hypothesizing further, captured a live native crash log with `xcrun devicectl device process launch --device <udid> --console --terminate-existing com.pawid.pawid`. It printed immediately: `FirebaseAuth/OAuthProvider.swift:275: Fatal error: Please register custom URL scheme app-1-176910634345-ios-abb53710c73506c86641f8 in the app's Info.plist file.` — a native Swift `fatalError()`, which explains why it was invisible to the Flutter console (the whole process dies below the Dart VM). The required scheme is the Firebase iOS `appId` from `firebase_options.dart` (`1:176910634345:ios:abb53710c73506c86641f8`) with `:` swapped for `-`; the app's `Info.plist` only had the *different* `REVERSED_CLIENT_ID` scheme that TD-MIGRATION-AUTH had added, which is for the classic native `GIDSignIn` SDK path — not what `signInWithProvider(GoogleAuthProvider())` (the code this app actually uses) needs. Added the correct scheme as a second `CFBundleURLTypes` entry. Rebuilt with the owner's exact `flutter run --release --dart-define=...` command and reconfirmed with the same `devicectl --console` technique post-fix: no crash.
- Rebuilt and relaunched the app on the connected iPhone 12 twice: once to install the `Info.plist` fix, and a final time to leave a clean, normal `flutter run --release` session running for the owner to continue testing in.

## Features progressed

- F-011 / F-005 (scan camera, shared viewfinder): the blur false-rejection blocked real-photo scanning entirely; now fixed.
- F-002 (accounts & auth): Google Sign-In on iOS now completes instead of crashing.

## Architecture changes

None to canonical docs — both are config/calibration fixes within already-accepted architecture (Info.plist URL scheme registration is standard FirebaseAuth setup; the gate's Laplacian-variance approach is unchanged, only its threshold).

## Files modified

- `ai-service/app/config.py` (`gate_min_sharpness` 0.30 → 0.15, `sharpness_var_full_scale` 500.0 → 20.0, with a comment recording the calibration evidence)
- `ai-service/app/pipeline/real.py` (log the pre-band-filter ranked score, not the post-filter one — BUG-007's diagnosis)
- `ai-service/tests/test_gate.py` (`_natural()` fixture, two new regression tests)
- `app/ios/Runner/Info.plist` (added the `app-1-176910634345-ios-abb53710c73506c86641f8` URL scheme)
- `app/lib/data/ai_client/ai_client.dart` (`indexPhoto`: added, then fixed to send the required `storagePath` JSON body — BUG-006)
- `app/lib/data/dogs/dog_repository.dart` (Storage upload + `storagePath` instead of `inlineData`; calls `indexPhoto` after body-photo writes — BUG-005/006)
- `app/lib/features/dog_profile/presentation/dog_profile_screen.dart` (gallery renders `storagePath` via download URL, falling back to legacy `inlineData`)
- `app/lib/features/scan/presentation/scan_screen.dart`, `nose_camera_view.dart` (both capture paths now route through `captureAndPrepare`/`normalizeImage` — BUG-007)
- `firebase.json`, `storage.rules` (new — Storage rules deployed; currently auth-only, see TD-STORAGE-RULES)
- Docs: `docs/07-tracking/bugs.md` (BUG-003 through BUG-007), `docs/07-tracking/tech-debt.md` (TD-005b, TD-BETA-PHOTO Repaid, TD-STORAGE-RULES), `docs/07-tracking/decision-log.md`, `docs/07-tracking/dashboard.md`, `docs/04-engineering/onboarding.md` (iOS/Mac + gcloud/firebase-CLI snags)
- Cloud: `pawid-app-dev2` Storage bucket provisioned (`pawid-app-dev2.firebasestorage.app`, `US-EAST1`); `pawid-ai-dev` Cloud Run redeployed three times this session (`fbeea90-dirty` blur fix, then `FIREBASE_STORAGE_BUCKET` env update, then `fbeea90-dirty2` logging fix) — currently revision `pawid-ai-dev-00006-g6r`

## Addendum (same session, after continued field testing)

The owner kept field-testing and still hit "A little blurry" after the fix above — because the fix had only landed in the repo, not on the running Cloud Run service. `pawid-ai-dev` serves a built container image (`acb76dd`, from the 2026-07-23 deploy); there's no CI/CD auto-deploy (TD-001), and this session's sandbox had no `gcloud`/`firebase` CLI at all (confirmed via Spotlight + `brew list` — genuinely not installed, not a PATH issue). The owner installed both (`brew install --cask google-cloud-sdk`, `brew install firebase-cli`) and authenticated interactively (`gcloud auth login`, `firebase login`, via the `!`-prefixed real-terminal path) so this session could drive the real deploy. Confirmed via `gcloud run services describe` that no `GATE_*` env vars were overridden on the service (the stale values were purely the old code defaults). Rebuilt (`gcloud builds submit ...:fbeea90-dirty` — tagged `-dirty` since deployed ahead of a git commit, at the owner's explicit go-ahead to unblock field testing now rather than wait on commit ceremony) and redeployed; the new revision (`pawid-ai-dev-00004-52k`) is now serving 100% of traffic. Verified via `/v1/healthz` and by confirming the running revision's image digest matches the build. See [BUG-004](../bugs.md)'s deploy note for the full detail.

## Addendum 2 (same session): the real reason scans never matched

Even after the redeploy, the owner reported every scan — including of the dog's own exact registered photo — came back "no dog found." `/v1/healthz` showed `indexSize: 0`. Traced it fully: `AiClient` never called the AI service's indexing endpoint (`POST /v1/dogs/{dogId}/photos/{photoId}/index`) anywhere — registration only ever wrote to Firestore. That endpoint fetches images from Cloud Storage, but the app stores photos as inline base64 (`TD-BETA-PHOTO`), and no Storage bucket existed at all (`gcloud storage buckets list` showed nothing but the Cloud Build bucket). Filed as [BUG-005](../bugs.md).

Given the scope (new infra + app code + another device rebuild), asked the owner to choose between a one-dog manual unblock and doing the real fix now; they chose the real fix. Firebase Storage's first-time bucket provisioning has no CLI/API path (tried `firebase deploy --only storage`, the `firebasestorage.googleapis.com` Management API directly, and `gcloud alpha` — all confirm it's console-only), so the owner clicked "Get started" in the console (ended up in `US-EAST1`, a free-tier region — fine functionally, just non-local to the AI service's `asia-south1`). From there:

- Wrote `storage.rules` mirroring `firestore.rules`' registrant-only pattern via `firestore.get()` cross-checks; added the `storage` key to `firebase.json`; deployed
- Pointed `pawid-ai-dev` at the real bucket (`FIREBASE_STORAGE_BUCKET=pawid-app-dev2.firebasestorage.app` — the code default was a stale pre-migration placeholder, `AUTH_ENABLED`-style env override takes precedence so no code change needed there)
- `AiClient`: added `indexPhoto(dogId, photoId)` — best-effort, never throws, bounded `503` warmup retry, since registration's atomicity guarantee is about Firestore only, not the search index (`backfill_embeddings.py` is the existing safety net)
- `FirestoreDogRepository`: photos now upload to Storage (`dogs/{dogId}/photos/{photoId}.jpg`, `dogs/{dogId}/nose/{photoId}.jpg` per data-model.md's already-documented layout) and write `storagePath` instead of `inlineData`; `registerDog`/`addBodyPhotos` call `indexPhoto` for body photos after the Firestore batch commits (nose photos are uploaded but never indexed — ADR-0009). Scoped deliberately narrow: existing inline photos are left alone and still render via the pre-existing fallback path, not migrated
- `dog_profile_screen.dart`'s gallery updated to render either `inlineData` (legacy) or a Storage download URL (`storagePath`) per photo doc — needed because the gallery previously only rendered `inlineData` and would have silently gone blank for every new dog's photos otherwise
- `flutter analyze lib` clean, `flutter test`: 52/52 passed, rebuilt and reinstalled on the connected iPhone

This closes [TD-BETA-PHOTO](../tech-debt.md) (now Repaid). See [BUG-005](../bugs.md) for full detail and the decision-log for the infra-provisioning trail.

## Addendum 3 (same session): indexing didn't actually work, then matching didn't either — two more real bugs, both fixed and verified live

Addendum 2 declared BUG-005 fixed, but "the code is deployed" and "the feature works" turned out to be different claims — continued field testing immediately surfaced two more real bugs in the same chain, both found and fixed the same session rather than left as guesses:

- **[BUG-006](../bugs.md):** "Add photo" uploaded to Storage and wrote its Firestore doc correctly, but `/v1/healthz`'s `indexSize` never moved off 0. `--release` mode doesn't stream Dart output to the terminal at all (a second blind spot of that build mode, after BUG-003's native-crash silence) — switched to a **debug**-mode `flutter run` against the same device and immediately saw the real response: `400 INVALID_IMAGE`. `AiClient.indexPhoto` was POSTing with no body; the endpoint's `IndexRequest` schema requires `{"storagePath": ...}`. Fixed the request; verified via Cloud Run logs and `indexSize` moving 0 → 1.
- **[BUG-007](../bugs.md):** even with indexing genuinely working, scanning with the *exact same photo* just used to register the dog still scored ~0.46-0.49 — a self-match that should score ~1.0. That gap pointed at a real bug, not a threshold question. Traced every capture call site in the app: registration/"Add photo" run photos through `captureAndPrepare()` (two resize/encode passes — `image_picker`'s own downscale, then `package:image`'s normalize), but the scan screen's gallery picker and camera capture each skipped one or both passes, producing differently-processed bytes from the same source image. Different resize passes shift the server's detected bounding box, which shifts the embedder's crop, which was enough to tank similarity even for an identical source photo. Fixed both scan capture paths to route through the same shared pipeline. Verified live: the identical self-match test that scored ~0.49 before the fix scored a perfect `topScore: 1, band: "high"` immediately after.

Also fixed while diagnosing BUG-007: the AI service's own request logging was silently reporting `topScore: 0` on every `low`-band result, because it read the score from `match.candidates` *after* `build_match()` had already emptied that list (intentional — clients never see rejected candidates on `low`). Fixed to log from the pre-filter ranked list instead; without this the real 0.49 score would never have been visible and BUG-007 would have looked identical to BUG-005/006's "index is empty" symptom. Rebuilt and redeployed the AI service (`fbeea90-dirty2` → revision `pawid-ai-dev-00006-g6r`).

**One item deliberately left open, not silently shipped:** the *intended* Storage rule (registrant-only writes, via `firestore.get()` checking `registeredBy == request.auth.uid`, plus content-type/size limits) reproducibly 403'd even though the ownership values were confirmed to match directly in Firestore — the failure isolates to the `firestore.get()` cross-service call itself. Rather than keep guessing against the clock, fell back to an auth-only rule (any signed-in user can write any dog's Storage photos) to keep field testing moving, and logged it as [TD-STORAGE-RULES](../tech-debt.md) — **S1, a real currently-deployed security gap**, with the specific debugging leads recorded (Rules Playground, the Storage bucket's `US-EAST1` vs. Firestore's `asia-south1` region mismatch as a plausible cause, re-checking current `firestore.get()` syntax against Firebase's docs).

Also hit, and worked around, two pieces of iOS/Mac tooling flakiness unrelated to app code — both now documented in [onboarding.md](../../04-engineering/onboarding.md)'s snags table so the next session doesn't rediscover them from scratch: `flutter run` (debug mode) repeatedly hung at "Installing and launching..." from a stuck lldb attach (fix: kill stray `devicectl`/`lldb` processes and retry), and `gcloud`/`firebase-tools` turned out not to be installed at all on this Mac despite a past session's dashboard note claiming otherwise (installed fresh via `brew`, authenticated interactively).

## Problems encountered → solutions

- **Problem:** no `gcloud`, Python 3.11, or the project's `ai-service` venv were reachable from this session's shell, despite the dashboard recording them as installed on this Mac (a repeat of the PATH quirk session 001 also hit for `flutter`/`dart`). → **Solution:** for the blur-gate fix, avoided needing the real pytest environment by building a throwaway venv in the scratchpad with just `pillow`/`numpy` and directly re-running the *exact* algorithm (copy-verified against the real source) against a real photo — the evidence is about the algorithm's behavior, not about running the official test runner. Could not run the actual `pytest`/`ruff`/`mypy` gates in this session; the owner should run them locally to confirm before trusting this as fully gated.
- **Problem:** `xcrun devicectl device process launch --console` blocks until the app terminates, and backgrounding it with a trailing shell `&` inside an already-backgrounded tool call caused the process to be cut off prematurely (parent shell exiting reaped the child). → **Solution:** let the background-execution tool handle backgrounding directly, with no extra `&`; this gave a clean, complete capture both for the original crash and the post-fix confirmation.
- **Problem:** verifying the Google Sign-In fix without asking the owner to physically tap through the UI. → **Solution:** noticed the original crash fired within ~2 seconds of any app relaunch, not only when the sign-in button was tapped (Firebase Auth appears to validate the registered scheme eagerly). This meant the same `devicectl --console` relaunch technique used to diagnose the crash could also verify the fix — relaunched twice post-fix with no fatal error either time.

## Architectural decisions

- No ADR — both are bug fixes within already-accepted scope. Two decision-log lines added (see [Decision Log](../decision-log.md), 2026-07-25 entries).

## Lessons learned

- The project's own established practice — "check ground truth before guessing" (session 001's lesson) — paid off again, twice: a live crash log beat a second round of hypothesis-guessing on the sign-in crash, and replicating the actual gate algorithm against a real photo beat guessing at a new threshold number.
- A threshold "tunable on fixtures" is only as good as the fixtures. `tests/conftest.py`'s white-noise image was picked to be unambiguously "sharp" for contract tests, but its statistics (i.i.d. pixels) are nothing like a real photo's (spatially correlated), so it could never have caught a full-scale-constant miscalibration — the suite was green while the feature was badly broken. Worth checking other "tunable on fixtures" constants in the codebase (TD-003's match-confidence bands are the obvious next one) for the same failure mode before trusting their test coverage.
- When a native-layer (non-Dart) crash is suspected, `xcrun devicectl device process launch --console` against an already-paired device is a fast, no-Xcode-GUI way to get a live crash log — faster than waiting for a synced crash report or opening Xcode's Devices window.
- **"It's deployed" and "it works" are different claims, and this session repeatedly conflated them until live testing forced the distinction** — the blur fix wasn't live until redeployed (BUG-004), the index endpoint wasn't being called until BUG-005/006 were both fixed, and even a genuinely-working index still produced wrong answers until BUG-007 fixed the capture pipeline. Each "should be fixed now" claim before actually re-testing on the device turned out to be premature at least once. The fix: don't declare something fixed from code review alone when a cheap real-device re-test is available — do the re-test first.
- **`--release` mode has two independent blind spots**, both hit this session: no Dart console output at all (BUG-006 needed debug mode to see), and native crashes are silent there too (BUG-003 needed `devicectl --console` regardless of build mode). Knowing which tool reveals which class of failure mattered more than any single fix.
- **A "the exact same input should score ~1.0" self-match test is a cheap, powerful sanity check** — it caught BUG-007 (capture-pipeline inconsistency) immediately, because a score of 0.49 on a literal self-match has no innocent explanation, unlike a mediocre score on two different photos of the same dog (which could plausibly just be an uncalibrated model, per TD-003). Worth keeping as a standing manual check whenever the capture or embedding path changes.
- **Not every bug gets fixed before a session ends, and that's fine as long as it's loud, not silent.** TD-STORAGE-RULES is a real, currently-deployed security gap that three live-debugging rounds didn't resolve. Recording exactly what was ruled out (the ownership *values* matched; the `firestore.get()` *call* is the suspect) is more useful to whoever picks this up than either hiding the gap or leaving a vague "todo: fix rules."

## Technical debt

- **Created:** TD-005b (no crash reporting meant this crash was invisible until manual field testing; folds into TD-002's existing M5 decision); **TD-STORAGE-RULES** (S1 — Storage rules temporarily relaxed to auth-only; see Addendum 3)
- **Resolved:** TD-BETA-PHOTO (Repaid — see Addendum 2/3, BUG-005/006/007)

## Current blockers

- **TD-STORAGE-RULES (S1)** — the deployed Storage rule is auth-only, not registrant-only. Real security gap, not yet fixed; debugging leads recorded in the tech-debt row. Should be the first thing picked up next session.
- Nothing else blocks the scan/register loop — verified end-to-end this session (register/add-photo → index → scan → correct `high`-band self-match) for the first time ever on this project.
- The blur-gate and match-confidence thresholds are still placeholders tuned from single reference points, not field-calibrated values (TD-003) — expected to need revisiting once real `field-v1` dog photos exist, not a bug.
- This session's local `ai-service` test/config changes were verified by direct algorithm replication and live Cloud Run logs, not a real local `pytest` run (no Python 3.10+/project venv was reachable in this sandbox) — worth a real `pytest` run to double-check gate/ranking changes are covered.

## Next recommended actions

1. **Fix TD-STORAGE-RULES properly** before registering more real dogs at any real scale — the current rule lets any signed-in user overwrite any dog's photos.
2. Register real street dogs with the wizard — the full register → index → scan loop is now verified working end-to-end on a real device for the first time.
3. Watch how the recalibrated blur gate and match thresholds behave across a range of real dog photos (not just one self-match test) — tighten/loosen as real data comes in (TD-003).
4. Nothing from this session is committed to git yet — decide whether/how to commit before continuing elsewhere (see dashboard's standing reminders).

## Open questions raised

- none
