# 2026-11-25 · Session 001: "Is this Fofo?" in the app

> **Objective:** Round 5c, Snoutbook 4 (app side of ADR-0036, points 6 and 7). Ask "Is this <name>? Yes / No" after a scan, give the admin a "Sightings to review" screen and owners a "Learned photos" list, and reword the Privacy Policy and the in-app text to match.

**Outcome:** Branch `feat/scan-confirm-app` (PR into `build/round5`). App and `site/privacy.html` only. The server side and the rules are Snoutbook 7's (`feat/scan-confirmations`, ADR-0036). Built against a fake repository. Nothing was written to Firestore, nothing was deployed, and no TestFlight build was made.

---

## What changed

- **Response parsing** (`ai_client.dart`, `scan_result.dart`): `ScanResult` gains `rank` (the shown row's 0-based index in `match.candidates`), `breedAgreement` and `confirmation` (`ConfirmationTicket`: `scanId`, the decoded crop bytes, `breed.top` as `breedTop3`, `pipelineVersion`). A missing or unreadable block gives null, and then the app asks nothing. `ScanCandidate` gains `rank` and `breedAgreement`.
- **Data layer** (`lib/data/confirmations/scan_confirmation.dart`): `ConfirmationRepository` and its Firestore implementation, per ADR-0036 §3.
  - An owner's "yes" and every "no" are a plain create. Anyone else's "yes" is a transaction that also writes `confirmQuota/{uid}`. The app refuses a 21st before writing it.
  - Review updates only `status`, `reviewedBy` and `reviewedAt`, and deletes the crop on a rejection.
  - Remove deletes the doc.
  - The admin flag comes from the ID token's `admin` claim. `config/` is not read.
  - Learned photos query: `dogId, confirmerUid == me, answer == yes, status == approved` (ADR-0037: an owner can read and remove only what they confirmed).
  - The model never carries `confirmerUid`.
- **Prompt** (`confirm_prompt.dart`): the question appears under the top row in all three result views.
  - On an unsure camera scan it replaces the old "Yes, it's Fofo" meet button, and its "yes" also makes the meet.
  - The first "yes" shows a note ("Before you say yes"), remembered in SharedPreferences.
  - A refused write says "Couldn't save that." and lets the person try again.
- **Sightings to review** (`/settings/review`, row on You): admin only. Vortex ruled mid-session (ADR-0037) that owners get no review UI and never see others' confirmations; the first cut had a `config/confirmations.reviewer` switch and an owner query, both removed.
  - Each item shows the crop beside the dog on file, "Match N%" and Same breed / Breeds differ / Breed unknown, with Approve and Reject.
  - Who confirmed is never shown.
- **Learned photos** on the dog page: owner only, and hidden when empty. Remove asks first.
- **Account deletion** also deletes the person's own confirmations (`confirmerUid`) and `confirmQuota/{uid}`.
- **Privacy Policy** 7.1 and 7.8–7.12 (7.10: others' confirmations go to Snoutbook for review and the owner isn't shown who confirmed; 7.12: Learned photos are the owner's own), the section 3 ledger, the processors table, 12.1(c), 13.2 and 13.4. The in-app "Your data" text says the same.

## Tests

- `test/data/scan_confirmation_test.dart`: the create for an owner, someone else and a "no"; `scan` equals the receipt; the UTC quota day and count, and the 21st refused; breed wording.
- `ai_client_test.dart`: the block, rank and breed are read; five broken or missing blocks give null.
- `scan_result_view_test.dart`: no receipt means no question; "No"; the first "Yes" note and the meet, ending in "Sent for review"; Cancel; a refused write; several candidates.
- `sightings_review_test.dart`: only the admin sees the row; Approve, Reject; Learned photos with Remove.
- The tests run in CI only (no Flutter on berry).

## Open

- Rules on dev2 (General) are needed before a real device can write.
- The owner side of deletion: Snoutbook 7's daily job deletes confirmations whose owner no longer matches the dog's `registeredBy`.
