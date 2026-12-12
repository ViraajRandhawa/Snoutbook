# 2026-11-25 · Session 002: Scan confirmations, rules and service

> **Objective:** Round 5c, Snoutbook 7. Build the server side of [ADR-0036](../../02-architecture/decisions/ADR-0036-scan-confirmations.md): the Firestore rules and indexes for `scanConfirmations`, the receipt and response fields in `/v1/analyze`, approved "yes" crops learned as reference photos, and the purge coverage. Mid-session, Vortex ruled on the review question; that is [ADR-0037](../../02-architecture/decisions/ADR-0037-confirmations-admin-review.md). The app side is Snoutbook 4's ([devlog 2026-11-25-001](2026-11-25-001-scan-confirm-app.md), PR #45).

**Outcome:** Branch `feat/scan-confirmations`, PR #44 into `build/round5`. Nothing was deployed, and nothing was written to dev2 or prod2. General deploys the rules, the indexes, the `scanReceipts.expireAt` TTL and the admin claim, then the Modal deploy and the berry recreate (steps in the PR).

---

## What changed

- **Rules** (`firestore.rules`, the "Scan confirmations" block):
  - A confirmation must match its service-written receipt field by field: same scan, a dog the scan returned, and the dog's real owner as `ownerUid`.
  - An owner's "yes" and every "no" are `approved` at once.
  - Anyone else's "yes" is `pending` and must come with the `confirmQuota/{uid}` counter (20 a day) in the same write.
  - Only the admin reviews (ADR-0037). The first build read a reviewer setting from `config/confirmations` (`admin`, `owner` or `both`); Vortex's ruling removed it and closed `config` again. A reject drops the crop.
  - Only the sender and the admin read or delete a confirmation, so the dog's owner never sees who confirmed. The person themself may delete their quota doc.
  - `scanReceipts` is closed to clients.
- **Indexes:** three `scanConfirmations` composites: a person's own learned photos of a dog (`dogId, confirmerUid, answer, status`, no orderBy), admin review (which also serves the 30-day expiry), and the service listener. The owner-review index went with ADR-0037. A TTL on `scanReceipts.expireAt`.
- **`/v1/analyze`:**
  - Each candidate carries `breedAgreement`, omitted when either side is open (no breed, or Indie/mixed).
  - A signed-in scan with candidates writes a receipt in one bounded try. The receipt holds the rows with a **0-based** rank (as the app sends it), the breed top-3, `pipelineVersion` and the crop's SHA-256.
  - The response then carries `confirmation {scanId, crop}`. If the receipt write fails, the confirmation is left out and the scan answers as before.
- **Learned photos** (`app/pipeline/real.py`, `app/pipeline/confirmations.py`, store methods):
  - Approved "yes" documents reach the pipeline through a third listener on berry, and through the rebuild on both berry and Modal.
  - Each crop is checked against the receipt hash (a receipt past its TTL passes), embedded once per model and compared with the dog's photos (≥ 0.97 is a duplicate).
  - The result is written in a transaction where the first writer wins. A skip is final for that model.
  - The newest 20 per dog join the gallery as `c:<scanId>`. An archived dog holds them out of search, and a delete takes them out.
  - The kill switch is `LEARN_CONFIRMATIONS=off`, in the berry compose (`SNOUTBOOK_AI_LEARN_CONFIRMATIONS`) and in the Modal env.
- **Purge:**
  - `erase_dog` deletes the dog's confirmations, even when a report holds the dog.
  - The new daily Modal job `expire_confirmations` (03:30 IST) auto-rejects pending answers older than 30 days and deletes any "yes" whose dog lost its owner (the owner side of account deletion, agreed with Snoutbook 4). It is a dry run until `EXPIRE_CONFIRMATIONS_LIVE`.

## Tests

- Rules: `tools/rules_suite.js`, with a new section covering create, read and queries, admin-only review (including a leftover `config` document that must change nothing), delete, quota, receipts and closed config. The first build passed CI 300/300 (run 45566382743); the ADR-0037 version is on PR #44's CI.
- Service: `ai-service/tests/test_confirmations.py`, run on berry with real FAISS and fake models. It covers the receipt and its rows, the crop limits, `breedAgreement`, a receipt failure, learning and each skip reason, the first-writer-wins case, a review ending mid-learn, delete, the cap, rebuild and the kill switch.
- Jobs: `deploy/modal/test_expire_confirmations.py` and two `erase_dog` cases in `test_purge_deleted.py`, also in the `modal-jobs.yml` CI.

## After the merge: receipts without TTL

General deployed the rules and indexes to dev2 after #44 and #45 merged (build/round5 e370269). The TTL policy on `scanReceipts.expireAt` was refused: "Project pawid-app-dev2 has billing disabled". Without it, receipts would never go, and each holds a uid and per-dog scores long past the 24 hours the Privacy Policy implies.

- `expire_confirmations` gained a step 3, on branch `fix/scan-receipt-expiry`: it deletes receipts more than an hour past `expireAt`. It uses a single-field range query (automatic index), projects to `expireAt` so the uid and scores are never read, shares the run's `MAX_DOCS` cap, counts the deletions in the summary and respects the dry run.
- The TTL override stays in `firestore.indexes.json`. Once billing exists it deploys, and the job's step finds nothing.
- The job is still a dry run until `EXPIRE_CONFIRMATIONS_LIVE`, so receipts pile up until that flag is flipped. Reading the first dry run soon matters more now.
- Tests: four new cases in `test_expire_confirmations.py` (grace hour, dry run, shared cap, a full run leaving receipts for tomorrow), and the projection test also checks the receipt query.

## After the Modal deploy: two missing indexes

General's first manual run of `expire_confirmations` (dry run, after #46 merged, build/round5 e68fbc9) failed with FailedPrecondition, "query requires an index", on `scanConfirmations (status, createdAt ASC)`. The note under Indexes above was wrong: the admin review index is `createdAt` DESC, and the step 1 range on `createdAt` needs ASC. The rules emulator never runs the jobs' queries, so CI could not catch it. General created the index on dev2 by hand; branch `fix/expire-index` adds it to `firestore.indexes.json`.

- Step 3 would have failed next: the `scanReceipts.expireAt` field override had `"indexes": []`, the usual setting for a TTL field nobody queries, which removes the automatic index the receipt range query needs. The override now keeps an ascending index.
- Step 2 (`answer == "yes"`, then single dog reads) and `erase_dog` (`dogId ==`) use automatic single-field indexes, and the service listener has its composite.
- The error reached Modal's log only as a SerializationError, because google's exception does not pickle. The four Firestore crons now run through `_run_firestore_job` in `snoutbook_ai.py`, which prints `Type: message` and raises a plain RuntimeError with it.

## After the berry rebuild: the kill switch was missing from the repo compose

"What changed" above says the berry compose carries `LEARN_CONFIRMATIONS`. It didn't. The line went into `/srv/docker/snoutbook/compose.yaml` by hand (backup `compose.yaml.bak-20261125-125340`), never into `deploy/berry/compose.yaml`, so `install.sh` dropped it at 13:40 (backup `compose.yaml.bak-20261125-134031`). Learning stayed on through the config default, but `SNOUTBOOK_AI_LEARN_CONFIRMATIONS=off` did nothing on berry. Branch `fix/berry-learn-switch` adds the line and its comment to the repo compose, identical to that backup. From now on, berry deploy files change only in the repo (General's rule).

## Open

- Snoutbook 4's app has to follow ADR-0037: Learned photos query by `confirmerUid`, no owner review screen, no `config/confirmations` read. The Privacy wording about the owner seeing a confirming account can go.
- `EXPIRE_CONFIRMATIONS_LIVE` stays off until the first dry run's summary has been read.
