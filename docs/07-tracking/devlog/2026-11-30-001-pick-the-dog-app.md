# Devlog 2026-11-30-001: Pick the dog, the app side

> **Purpose:** Records development session 001 of 2026-11-30 (app).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0036](../../02-architecture/decisions/ADR-0036-scan-confirmations.md), [copy drafts](../../06-operations/store-submission/pick-the-dog-copy-draft.md)

| Field | Value |
|---|---|
| **Date** | 2026-11-30 |
| **Session objective** | Round 6, app: a scan offers the dogs nearby, the scanner picks one, the pick is kept for training and is a small game against Snoutbook's own guess |
| **Confidence level** | Medium. Everything is tested in CI only (no Flutter on this machine), against fakes; no scan has been made against a service with `pick=1` |

## Tasks completed

- Ranking on the phone by distance, up to six dogs, an AI-only outside dog in one slot at most and only at band high. The exact spot never leaves the phone; the service still gets a geohash-5 cell.
- The pick screen: no score or "best match" before the pick, "None of these", then the reveal, tally and streak. No meet until the pick is saved, and only for camera scans.
- "None" starts Add dog with the photo and place; registering it links the scan to the new dog.
- A page to say where the dog was, when neither the phone nor the photo says.
- An answer without `modelId` (a service without picks) keeps the old result screens.
- Training opt-in on the pick screen and in Settings: off by default, remembered per account only once turned on, stored as `trainingOk: true` on a `yes` pick and otherwise absent.
- Reviewing a pick deletes its crop unless the opt-in was on (ADR-0039, service branch); "Learned photos" leaves out picks that may not teach.
- The emulator tour passed for the first time (run 46375740291): the runner has 2 vCPUs, so the emulator now gets 2 cores and 2 GB, with the Gradle daemons stopped and the prebuilt APK driven. Its pick shots ran signed out, without the app's paper; the harness now fakes the profile write and paints it.
- An unsure breed guess reads "Looks mixed, or hard to tell" instead of "Looks mostly Mixed / unsure".
- PR #51 merged in (emulator tour, lost camera photo), and the tour now walks the pick screens.
- Copy drafts for the listing, App Review notes, privacy page, iOS location string and first-pick note. None of it is live; the first-pick note ships in the code and waits on Q-006.

## Decisions

- `confirmQuota` used up: the person still sees the reveal, but the pick is not saved and earns no points.
- A "none" that can't be written never holds up adding the dog; it is then not linked.
- "None" never counts toward the tally or breaks a streak, so nobody is nudged into naming a wrong dog.
- The tour runs on pull requests that touch `features/scan/presentation`.

## Still open

- Q-006 wording and the retention promise (Vortex).
- The "Your data" paragraph in Settings and the privacy page (§ 5.3, § 5.4) need Vortex's wording before this build ships.
- `ADR-0038` and the rules are on the service branch; the two must merge together.
