# 2026-11-25 · Session 002: Scan confirmations, rules and service

> **Objective:** Round 5c, Snoutbook 7. Build the server side of [ADR-0036](../../02-architecture/decisions/ADR-0036-scan-confirmations.md): the Firestore rules and indexes for `scanConfirmations`, the receipt and response fields in `/v1/analyze`, approved "yes" crops learned as reference photos, and the purge coverage. The app side is Snoutbook 4's ([devlog 2026-11-25-001](2026-11-25-001-scan-confirm-app.md), PR #45).

**Outcome:** Branch `feat/scan-confirmations`, PR #44 into `build/round5`. Nothing was deployed, and nothing was written to dev2 or prod2. General deploys the rules, the indexes, the `scanReceipts.expireAt` TTL and the admin claim, then the Modal deploy and the berry recreate (steps in the PR).

---

## What changed

- **Rules** (`firestore.rules`, the "Scan confirmations" block):
  - A confirmation must match its service-written receipt field by field: same scan, a dog the scan returned, and the dog's real owner as `ownerUid`.
  - An owner's "yes" and every "no" are `approved` at once.
  - Anyone else's "yes" is `pending` and must come with the `confirmQuota/{uid}` counter (20 a day) in the same write.
  - Review follows `config/confirmations.reviewer` (`admin` by default, `owner`, or `both`); a reject drops the crop.
  - The confirmer, the owner or an admin may delete a confirmation; the person themself may delete their quota doc.
  - `scanReceipts` is closed to clients.
- **Indexes:** four `scanConfirmations` composites, matching Snoutbook 4's queries (a dog's learned photos without orderBy, owner review, admin review), plus the service listener. A TTL on `scanReceipts.expireAt`.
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

- Rules: `tools/rules_suite.js`, with a new section covering create, read and queries, review under each reviewer setting, delete, quota, receipts and config. CI passed 300/300 (run 45566382743).
- Service: `ai-service/tests/test_confirmations.py`, run on berry with real FAISS and fake models. It covers the receipt and its rows, the crop limits, `breedAgreement`, a receipt failure, learning and each skip reason, the first-writer-wins case, a review ending mid-learn, delete, the cap, rebuild and the kill switch.
- Jobs: `deploy/modal/test_expire_confirmations.py` and two `erase_dog` cases in `test_purge_deleted.py`, also in the `modal-jobs.yml` CI.

## Open

- Vortex still has to rule on the reviewer choice and on whether the owner may see `confirmerUid`. General is putting both to him. Snoutbook 4's Privacy wording covers the owner seeing that an account confirmed a sighting.
- `EXPIRE_CONFIRMATIONS_LIVE` stays off until the first dry run's summary has been read.
