# ADR-0031: The pack board: points written only by the AI service, recounted nightly

> **Purpose:** How Snoutbook scores people for adding and meeting dogs, who may write those scores, and what keeps them honest and inside the free tier.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Data Model § scores](../data-model.md#scoresuid) · [API spec § POST /v1/meets](../api-spec.md#post-v1meets) · [ADR-0029](ADR-0029-scan-area-breed-first.md) (scan path, `source`) · [ADR-0030](ADR-0030-delete-for-good-and-archive.md) (delete takes the records)

## Decision

Round 3 (General's brief, 2026-11-20; Vortex picked design A on 2026-11-21: the board on the You tab, levels on the own card, "this week" as the default, city boards later).

1. **Points.** Add a dog **+10** (at most 20 a day, India time). Meet a dog **+5**, and the first person ever to meet it **+10 more**. Someone new meets a dog you added: **+3** to you. Nothing for your own dog, a dog you met before, a **gallery photo**, a "Could this be…?" result you didn't confirm, or adds past the day's cap. Levels on the own card: Pup 0 · Sniffer 50 · Tracker 150 · Ranger 400 · Pack leader 1000.
2. **A meet is a confident camera scan of someone else's active dog.** `POST /v1/analyze` decides it (`app/api/meets.py`): the request says `source` (`camera`, the default for older apps, or `gallery`); band `high`; the top candidate is not the caller's; and its score is under **0.97** (`NEAR_COPY`), because a score that high is the dog's own photo shown on a screen, not a dog on the street. A `mid` scan from the camera remembers its candidates for 10 minutes (`pendingMeets/{uid}`), and **Yes, it's X** (`POST /v1/meets`) turns one of them into a meet. A board failure is logged and never fails the scan.
3. **An add is a dog's first photo that made it into search** (`POST …/photos/{photoId}/index` with `indexed: true`), once per dog.
4. **Only the AI service writes** `meets`, `adds`, `pendingMeets` and `scores` (Admin SDK, `app/admin/scoreboard.py`). Clients read `scores` (any signed-in person: the board) and their own `meets` and `adds`, and may delete their own (account deletion); nothing else. A meet's id is `{uid}_{dogId}` and it is `create`d, so a race fails its batch instead of counting twice.
5. **Each score carries this week's numbers beside the all-time ones** (`weekKey` = ISO week in IST, Monday to Sunday). The first write of a new week starts them again from zero, so "this week" is one query: `weekKey == current`, `weekPoints > 0`, ordered, limit 50. The app reads an older `weekKey` as zero. Top 50 rows; a value of 0 is never listed.
6. **The nightly recount** (`deploy/modal/recount_scores.py`, 03:15 IST) recomputes every score from the records and writes only those that differ. That is how points drop when a dog is archived, deleted or loses its registrant (account deletion), how a lost increment is put right, and how a changed display name reaches the board. Dry run until `RECOUNT_LIVE`.
7. **Names are hidden by default.** A person shows as "a neighbor" until they turn on **Show my name on the pack board** (`PUT /v1/board/me`); only then does their score carry `name`. No photo, place or note is ever on the board.

## Consequences

- Free tier: a meet costs 4 reads and 3 writes, an add 2 and 2, a "Could this be…?" scan 1 write, a board view one query of at most 50 documents plus the person's own score. The recount reads every dog, meet, add and score (and each scored person's user document) once a night: about 8,000 reads at 1,000 dogs, 5,000 meets and 500 people, under a fifth of the 50k a day. Past about 20,000 records it should become incremental (only dogs whose status changed that day).
- Archiving a dog takes its points away the next morning, and restoring brings them back; deleting it for good takes its meets and add with it at once (`erase_dog`).
- A new dog that is a lookalike of someone else's registered dog still earns its add: the index route cannot yet tell a lookalike from a duplicate registration. Left for later.
- Deploy order: rules and indexes (wait for the indexes), the AI service, the Modal jobs, then the app. An older app keeps working: it sends no `source` (camera) and ignores `meet`.

## Alternatives considered

- **Client-written scores under rules.** Rules cannot check that a scan happened or that a dog is someone else's without the photo and the index, so anyone could award themselves points. Rejected.
- **Counting at read time** (an aggregation query per row). 50 rows × 3 metrics per view is far over the read budget. Rejected.
- **Points for gallery photos.** A photo of a photo proves nothing about meeting the dog; Vortex did not object to leaving them out.
- **Cloud Functions triggers.** Not on the free plan in this project (ADR-0004, ADR-0024). The AI service already sees every scan.
