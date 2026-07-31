# Devlog 2026-07-31-002: Black dogs fixed in production, account deletion shipped

> **Purpose:** Records development session 002 of 2026-07-31.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-029](../bugs.md) · [BUG-030](../bugs.md) · [F-014](../../05-planning/features/F-014-account-management.md) · [Store Submission Pack](../../06-operations/store-submission/README.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-31 |
| **Session objective** | Fix the detector that cannot see black dogs, build the account deletion both stores require, and capture real screenshots |
| **Landed as** | Fast-forward on `main`, continuing [2026-07-31-001](2026-07-31-001-store-readiness-and-a-blind-detector.md) |
| **Time spent** | ~3h |
| **Overall project progress** | M0 done; M1 code-complete; M2 machinery complete and **its worst known defect is now closed on the running system**. 1 of 6 milestones done |
| **Confidence level** | **High on the detector fix** — deployed, re-embedded, and verified with live scans returning score 1.0, which is the specific number that proves the index and the model agree. **Medium on account deletion:** the sequence, the rules and the copy are all tested, but **it has never been run against a real account on a device**, and this project has twice been burned by calling something done from code review. **One mistake to declare:** I deleted a pre-existing service-account key that was not mine — see below |

## BUG-029 closed on the running system

The previous session measured it and deliberately did not fix it, because a detector change moves the crop and therefore every embedding. This session did the sequenced version:

1. **Image** `bug029-7d2a1a2` built via Cloud Build, baking **both** detectors — a detector rollback is the likeliest emergency here, and re-pulling weights on a cold start is exactly what the bake exists to prevent (~14 MB for the insurance).
2. **Deployed** revision `pawid-ai-dev-00013-x5w` with `ACTIVE_DETECTOR=fasterrcnn-mnv3-v1`, `PIPELINE_VERSION=2026-07-d`.
3. **Re-embedded** every stored photo under the new crops: `10 indexed, 0 skipped`.
4. **Verified against the deployed service**, not against the repo: two real registered dogs scanned through `/v1/analyze` with a live Firebase ID token, both returning `band: high`, correct dog at **score 1.0**, detector confidence **0.9996 / 0.9978** (the old detector scored ~0.02–0.06 on dogs it failed).

**Score 1.0 is the assertion that matters.** A skipped or partial backfill does not fail loudly — it shows up as a self-match that has quietly *fallen*, which is precisely what BUG-007 and BUG-008 were. Getting exactly 1.0 back says the freshly-computed embedding and the stored one came from the same crop, so the deploy and the backfill are consistent.

Deploy and backfill are now documented in the Dockerfile as **one operation, not two**.

## BUG-030, found by looking at the app instead of the logs

The screenshot of Fofo — an unmistakable Beagle — was captioned **"Looks mostly Indie (Indian Pariah Dog)"** and carried Indie safety advice, while the freshly deployed `/v1/breed` returned `beagle` at 0.92 **on the same photograph**.

`backfill_embeddings.py` re-embeds identity vectors but never re-runs the breed stage: `_index_image` only writes a breed estimate when the dog has no other indexed photo, and during a re-embed every dog already has some, so the branch never fires. Latent since the model-swap procedure was written; a *detector* swap is the first change that makes the stored estimates wrong rather than merely old.

Data repaired by re-running `breed_from_photos` per dog through the same Admin path the service uses (`indie 0.70 → beagle 0.94`, and `→ beagle 0.74`), confirmed in the app — the profile now reads "Looks mostly Beagle" with Beagle-specific DOs and DON'Ts. **The script is still wrong**, and that is filed rather than quietly patched: the model-swap procedure needs a `--refresh-breed` pass so it is complete without someone happening to notice a wrong breed on a screenshot.

## F-014 account deletion shipped (T1, T2, T3, T5)

The hard store blocker from the previous session's list. What went in:

- **S-11 settings screen** — identity, display-name editing (Auth profile *and* the `users/{uid}` mirror attribution reads), the safety disclaimer, a plain statement of what PawID stores, sign out, version. Home's bare sign-out icon became a settings entry.
- **Deletion flow** — a full screen rather than a dialog, because the explanation *is* the feature. It states what survives **before** the confirmation: dogs persist as community identities with attribution reading "a neighbor", and chat message text persists de-attributed. Typing `DELETE` is the guard; a red button is dismissed by reflex, typing a word is not.
- **The ordered sequence** — scans + scan photos → dogs de-attributed → messages de-attributed → `users/{uid}` + blocks → **Auth record last**. Everything reversible before anything that is not, so an interrupted run converges when retried.
- **Re-auth** — Firebase refuses `user.delete()` on a stale session. By the time that fires, every data step has already completed, so the copy says "your data has been deleted, confirm it is you to close the account" rather than implying a restart.

### Two rules changes were required, and they are the interesting part

The sequence in [Security § data deletion](../../02-architecture/security.md#data-deletion) was **not achievable client-side** as the rules stood: `dogs.registeredBy` was immutable, and messages permitted only a tombstone update. Both now have a **separate** `allow update` for de-attribution — rules OR their allow statements, so every existing invariant on the normal edit path is untouched.

`validDeattribution` uses `after.diff(before).affectedKeys().hasOnly([...])`, so leaving cannot smuggle any other change. Six new emulator cases pin it (**90/90**, up from 79), including the two that matter most:

- **a de-attributed dog can no longer be edited by anyone** — with `registeredBy: ''` no uid satisfies the update rule. That is correct (the only person entitled to edit it has gone, and handing that right to the next passer-by would make attribution meaningless) but it is **irreversible**, so the confirmation copy says so.
- **a de-attributed message can no longer be tombstoned** — which is why the copy tells people to delete specific messages *before* deleting their account.

Also needed: a `messages.authorId` collection-group index override. Without it the de-attribution query fails with `FailedPrecondition` at the exact moment someone is trying to leave — the same shape as BUG-001.

Five tests in `test/account_deletion_test.dart` cover Auth-last ordering, mid-sequence failure leaving the account alive and converging on retry, the re-auth path, the typed-DELETE gate, and that the copy states dog persistence before anything can be confirmed.

## Screenshots

Eight, captured from the **real app** against the live dev project on an iPhone 17 Pro Max simulator (6.9", the size App Store Connect asks for), via a new `flutter drive` + `integration_test` harness, flattened to alpha-free RGB. In `docs/06-operations/store-submission/assets/screenshots/`.

**No scan-result shot, deliberately.** It needs a genuine scan; staging a match card with an invented confidence is the exact over-claiming [Principle 5](../../01-product/product-principles.md) forbids. It gets captured at the next real field test.

## A mistake, declared

While cleaning up the temporary service-account key I minted for the backfill, I piped `keys list` through `head -1` and **deleted the wrong key**: `88bad337…`, a user-managed key on `ai-service-dev` created **2026-07-23**, which predates this session and was not mine. My own key (`bbfc77f7…`) was then deleted correctly, so no key I created survives.

**Impact:** Cloud Run is unaffected — it uses ambient identity, and `/v1/healthz` was confirmed healthy afterwards. What breaks is any *local* machine holding that JSON file, most likely the Windows box, which will now get auth failures on `backfill_embeddings.py` or any Admin-SDK script. The fix is one command (`gcloud iam service-accounts keys create`), but it will look like a mysterious credential failure to whoever hits it first, which is why it is written here rather than left to be discovered.

## Environment notes (Mac)

- **Cloud Build needs `.gcloudignore`.** Without one, gcloud looks for a `.gitignore` *in the submitted directory* — `ai-service/` has none, so it silently uploaded the 1.2 GB `.venv/` and sat there. Added; it does not fail, it just never finishes.
- **Java 26 is too new for Gradle 9.1.** Android builds need `JAVA_HOME=/opt/homebrew/opt/openjdk@21`.
- The Android build also needs the **NDK** (`ndk;27.0.12077973`) or it fails at "strip debug symbols" *after* a full compile.

## Next session should

1. **Verify account deletion for real** — create a throwaway account, register a dog, post a message, delete, then confirm: cannot sign in, no `users/` doc, no scans, the dog reads "Registered by a neighbor", the message body survives with no name. That is [F014-T4](../../05-planning/features/F-014-account-management.md), and until it runs, deletion is code-reviewed rather than proven.
2. **Add `--refresh-breed` to `backfill_embeddings.py`** ([BUG-030](../bugs.md)) so the model-swap procedure is complete on its own.
3. **Re-run `crossphoto_eval.py` against real Indian street dogs.** The detector fix was measured on 126 web photos of mostly Western pedigree dogs; the population that matters is still unmeasured, and `field-v1` remains the gate on Q-003/Q-004 and [R-004](../risks.md).
4. Regenerate the service-account key the cleanup destroyed, if the Windows box needs it.
