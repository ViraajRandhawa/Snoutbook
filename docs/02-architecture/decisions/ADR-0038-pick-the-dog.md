# ADR-0038: A scan offers the dogs of its area, and the person's pick is stored for review

> **Purpose:** Records what a `pick=1` scan returns, what its receipt and the stored pick hold, which rules check them, and when a pick earns a meet. Contract between the service and the app of round 6.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0020](ADR-0020-scan-always-surfaces-closest-dog.md), [ADR-0029](ADR-0029-scan-area-breed-first.md), [ADR-0035](ADR-0035-breed-gate-show-floor.md), [ADR-0036](ADR-0036-scan-confirmations.md) (each superseded in part, below) · [ADR-0031](ADR-0031-pack-board.md) (meets) · [ADR-0037](ADR-0037-confirmations-admin-review.md) (review, unchanged) · [Data Model](../data-model.md#scanconfirmationsscanid) · [API Spec](../api-spec.md)

## Context

Round 6, 2026-11-30. Vortex: the scanner is shown the dogs of the area, ranked on the phone mostly by location, and picks one or "None of these". Every pick is a labelled pair for a later model. The client is untrusted, as in ADR-0036: a modified app may name a dog the scan never offered, or invent a score.

The scan's own candidates are too few for this. They are at most 3, above the show floor (0.55), through the breed gate (ADR-0035). The dog in front of the person may be in none of them.

## Decision

**Parts of earlier ADRs this supersedes, for scans sent with `pick=1` only:**

- ADR-0035's show floor and breed gate do not apply to `areaScores`. They still shape `match.candidates`.
- ADR-0029's "the scan's cell only reorders candidates" no longer holds for the area list: the cell and its 8 neighbours now decide which dogs are offered.
- ADR-0036 § 2's "a confirmation block only when there are candidates" becomes "candidates or area dogs", and its `answer: yes|no` gains `none`.
- ADR-0020's closest-dog rule stays for `candidates`. The offer to the person is now the area list.

A scan **without** `pick=1` behaves exactly as before, so installed builds keep working.

### 1. The scan (`POST /v1/analyze`, form field `pick=1`)

- **`match.areaScores`**: `[{dogId, score?, breedAgreement?}]` for the active dogs of the scan's geohash-5 cell and its 8 neighbours. No floor, no breed gate, `score` absent when the dog has no indexed photo. Sorted by `dogId`, so the order says nothing. Absent when no geohash was sent. The app sorts, by location first.
- **Cap 200** (`area_cap`). The scan's own cell comes first. What the cap cuts is chosen by `hash(scanId + dogId)`, unrelated to score, and `match.areaTruncated` is `true` only when something was cut.
- **Other people's pets** are listed only with a pin on the map (`mapPins`, kind `pet`). The caller's own dogs are always listed. Pins come from a listener on `mapPins`, so a scan costs no Firestore read and a pin turned off leaves the list at once. While the listener is not up, other people's pets are left out: the check fails closed. Where listening is off (Modal) the pet pins come with each rebuild, so they can be up to the rebuild TTL (120 s) out of date.
- **`match.top`** = `{dogId, score}`: the first candidate, else the best-scored area dog, absent when neither has a score. **`modelId`** at the top level.
- **No automatic meet.** `meet` is null on a `pick=1` scan.
- **`confirmation`** is present when the candidates or the area list is non-empty.

### 2. The receipt

`scanReceipts/{scanId}` keeps ADR-0036's fields and adds `area` (`dogId → {score|null, breedAgreement|null}`, at most 200 entries), `topDogId`, `topScore` and `modelId`. The service alone writes it. `area` is exempt from indexing.

**It holds the scanner's area for 24 hours, under their `uid`.** A list of 200 nearby dogs roughly places the person. No client can read a receipt, and it is deleted 24 h after the scan (an hour later at most, by `expire_confirmations`, until TTL is enabled). Without `area` the rules could not tell a dog the scan offered from one it did not. The stored pick, the offer behind a meet and the logs hold no list of ids: logs carry counts only.

### 3. The stored pick (`scanConfirmations/{scanId}`)

| | `yes` | `none` |
|---|---|---|
| `dogId`, `ownerUid`, `crop` | present (as ADR-0036) | absent |
| `status` on create | always `pending`, the registrant included | `approved` |
| `confirmQuota` | taken (20 a day) | not taken |
| `pick` | `shownCount` 1-7, `pickedIndex`, `topShown`, `topDogId`, `topScore`, `modelId`, `appVersion` (≤ 32 characters) | `shownCount` 0-7, `topDogId`, `topScore`, `modelId`, `appVersion` |
| `scan` | the row's numbers from `rows`, or from `area` (then `rank` is null) | nulls |
| `newDogId` | never | once, by the sender, within 24 h, for a dog they registered; nothing else may change |

- **No shown ids are stored.** Only how many were shown, the index the person picked and whether the service's own top guess was among them. A list of shown ids would place the person and name every dog near them, for a benefit the counts already give.
- **A none is not a hard negative for `topDogId`.** The person said none of the dogs they *saw* was theirs. The service's guess may not have been among them (no shown ids are stored, and a none carries no `topShown`), so a none must not be used as "this is not `topDogId`".
- **Every pick waits for review**, the owner's own too. Old builds' owner "yes" still counts at once (ADR-0037). `none` never reaches the review queue.
- **An unreviewed pick is lost as a label after 30 days.** The auto-reject is unchanged and must not be lengthened: the crop is a person's photo and is kept no longer than reviewing needs.
- A `none` linked to a dog is deleted with that dog. `pick.topDogId` in somebody else's record can name a deleted dog, and nothing else.
- Account deletion removes a person's own picks (the app deletes by `confirmerUid`).

### 4. Meets

After the pick is stored the app calls `POST /v1/meets {dogId}`, unchanged on the wire. For a `pick=1` camera scan the service keeps only the `scanId` for 10 minutes (`pendingMeets/{uid}` = `{dogIds: [], scanId, at}`, no ids of the area: that would place the scanner). A meet is earned only if:

- the pick of that `scanId` is stored, by this person, for this dog, as a `yes`, and the stored `scan.score` is below 0.97 (a scan of a photo the dog was registered with earns nothing, and neither does a dog with no score);
- it is not the person's own dog, and this scan has not earned a meet yet.

The nightly recount drops a meet whose pick an admin rejected. The 30-day auto-reject does not take it back, because it says nothing about the pick.

## Consequences

- **What points do not stop.** A phone can send a false cell. It then gets a list of other dogs, but cannot see a higher score than the service gave them, and can still only earn one meet a scan, once per dog, after a stored pick.
- **Review load.** At 10 scanners a day, with about three picks each, about 30 pending picks a day. The hard cap is 20 a day per person, so 200 a day. The 30-day window holds the queue at about 900 at the expected rate and 6,000 at most.
- **Reads.** No read per scan. The pin listener delivers each pet pin once per start: about 35 pins → 35 reads, 200 → 200, 1,000 → 1,000, for one start, and one read per change after that. Without listening, the same number of reads for each rebuild (TTL 120 s on Modal, up to 720 a day if it never scales to zero; Modal does). A per-scan read of the pins would instead be one read per pet in the area, 35 / 200 / 1,000 for each scan. dev2 is on the free Spark plan (50,000 reads a day).
- **Order of deployment:** indexes and rules, then the service, then the app. Rules first, because old apps are unaffected by them and new apps need them.
- **Training labels.** A `yes` reviewed `approved` is a positive pair with its dog. Splitting by dog, the held-out Indian set and how many labels are needed are in the team's `review/model-bench.md`, not here.

## Open

- **Privacy policy 5.3** says the scan's cell is used only to rank and is "not stored". The receipt's `area` (§ 2) is derived from that cell and kept for 24 hours, so the sentence is true of the cell and not of everything derived from it. Vortex decides the wording; the app work should not ship before it.
