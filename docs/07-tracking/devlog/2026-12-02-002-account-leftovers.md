# Devlog 2026-12-02-002: What a deleted account leaves behind

> **Purpose:** Records development session 002 of 2026-12-02 (PR #56).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0043](../../02-architecture/decisions/ADR-0043-account-leftovers.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-02 |
| **Session objective** | Make policy section 13 true: photos' `uploadedBy` and reports after an account deletion. |
| **Time spent** | a few hours |
| **Overall project progress** | unchanged until merged and deployed |

- New upkeep job `account_leftovers` (a dry run until its counts are read), a rule that lets an uploader clear their own `uploadedBy`, and a best-effort step in the app's account deletion.
- Faults tested on the in-memory Firestore: permission denied after each write and a retry, a second run inside the first, a report re-opened or a photo deleted between read and write. The app step's order and time limit are tested; its Firestore calls were not run on a phone.
- The upkeep app runs both jobs even if the first fails.
- Policy draft 13.2 to 13.4 and the reports row in section 3; `delete-account.html` follows.
- Apple revocation: a failure is ignored in code. The error code holds no personal data, but the app sends no logs anywhere, so logging it would reach nobody; the pages say what the person can do.
