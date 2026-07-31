# Devlog 2026-07-31-003: The cascade detector, and driving the loop through the app

> **Purpose:** Records development session 003 of 2026-07-31.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-030](../bugs.md) · [BUG-031](../bugs.md) · [Model Registry](../../03-ai/model-registry.md) · [Testing Strategy](../../04-engineering/testing-strategy.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-31 |
| **Session objective** | Fix the bugs still open, then prove the register → scan loop **through the app's own UI** on several dogs, not just Fofo |
| **Landed as** | Fast-forward on `main`, continuing [002](2026-07-31-002-black-dogs-fixed-deletion-shipped.md) |
| **Overall project progress** | M0 done; M1 code-complete; M2's identification path now measured properly on 126 photographs and deployed at `2026-07-e`. 1 of 6 milestones done |
| **Confidence level** | **High on the detector work** — every claim is a measurement, and the important one contradicted the previous session's conclusion. **The headline caveat has not moved:** every number here comes from web photographs of mostly Western pedigree dogs. `field-v1` is still the measurement that decides anything |

## The previous session's fix was not as good as it looked

Session 002 swapped `ssdlite-mnv3-v1 → fasterrcnn-mnv3-v1` to close [BUG-029](../bugs.md), and it did close it. This session re-tested [BUG-027](../bugs.md) (resting dogs) rather than assuming the swap had also closed *that* — and it had not, in a way that mattered:

On a 10-photo resting set the two detectors each passed **exactly 5 — and not the same 5.** FasterRCNN rescued a dog lying in the Oval Office (0.000 → 0.815) and **lost a large, sharp, well-lit Indian Pariah dog asleep on sand: 0.983 → 0.064.** Invisible, against a 0.5 gate. That is the target population in its most characteristic pose.

So the swap shipped yesterday was never a clean win — it was a differently-shaped loss, and the loss landed on Indian street dogs. Filed as [BUG-031](../bugs.md).

**Fix: `cascade-ssdlite-frcnn-v1`.** Run SSDLite; consult FasterRCNN *only* when SSDLite returns nothing above `gate_min_dog_confidence`; keep whichever is more confident. Cascade rather than ensemble so the cost is paid only where it buys something — the common path costs what SSDLite always cost, and the ~+480 ms second pass lands only on photos that were about to become a "No dog found" screen. The threshold is read from settings, not hardcoded, because the cascade's whole job is predicting what the gate will do.

Five torch-free unit tests pin the selection logic, including the one that *is* this bug: **a worse second opinion must never overwrite a better first one.**

### Measured on all 126 photographs

| | `ssdlite` | `fasterrcnn` | **`cascade`** |
|---|---|---|---|
| photos clearing the gate | 74 / 124 | 99 / 124 | **103 / 124** |
| black-coated dogs | 11 / 38 | 23 / 38 | **25 / 38** |
| resting dogs | 5 / 10 | 5 / 10 | **6 / 10** |
| held-out scans that reached ranking | 17 | 23 | **26** |
| **top-1 accuracy** | 94.1% | 95.7% | **96.2% (25/26)** |

**The reading that matters:** top-1 barely moves between configurations — the embedder was never the problem. What moves is *how many photographs get answered at all*, 17 → 26, a 53% increase in usable scans from a detection change alone. An accuracy figure quoted without its rejection rate would have made all three look equivalent, which is exactly the mistake the nine-photo run made.

Deployed as revision `pawid-ai-dev-00014-hb6`, `PIPELINE_VERSION=2026-07-e`, re-embedded with the new `--refresh-breed`.

### Verified in production, on the dogs that started this

- **Sunny** — could not be registered *at all* two sessions ago — detects at **0.8928**.
- **Bo** and **Barney** are now *seen* and rejected as **"too far away"**, an actionable message, instead of the old "no dog found". A different and correct failure mode.

## BUG-030 fixed

`backfill_embeddings.py --refresh-breed` re-estimates every dog through the same `breed_from_photos` aggregate path registration uses, so a backfilled dog ends up with exactly the estimate it would get if registered today. A dog whose photos all fail the gate is left untouched rather than cleared — an absent estimate beats a fabricated one. Ran live: `10 indexed, 0 skipped, 2 breeds refreshed`.

[Embedding & Search § model swap](../../03-ai/embedding-and-search.md) now documents what an embedder-only procedure missed: **deploy and backfill are one operation**, a detector swap needs `--refresh-breed`, and the verification is that a real scan self-matches at **1.0** — the only cheap signal that catches a half-finished backfill.

## Two S3s reviewed and deliberately left open

Written down because "not fixed" and "not looked at" should not be indistinguishable:

- **[BUG-017](../bugs.md)** (orphaned Storage objects): reversing the order does not remove the failure, it moves it. Commit-then-upload leaves a dog pointing at photos that do not exist — visible to users and index-breaking — where an orphan is inert and merely wasteful. The real fix is an Admin-credentialed sweeper, which is ops work.
- **[BUG-021](../bugs.md)** (unstable `breedEstimate`): materially reduced, since `--refresh-breed` now rewrites estimates from the aggregate and both Fofo docs converged on `beagle`. The write path at registration is unchanged, because fixing it means either fetching every sibling photo on a hot request or inventing a "registration complete" signal — a design decision, not a patch.

**[BUG-027](../bugs.md) is reduced, not closed.** Four resting photos still fail, including a sleeping Indie that *neither* detector sees (0.034 / 0.000). Closing it needs a model trained on dogs rather than on COCO.

## Three harnesses, three questions

The session added the third, and [Testing Strategy](../../04-engineering/testing-strategy.md) now spells out why they are not substitutes — using the wrong one is how a model gets declared fine on evidence that never tested it:

| Harness | Question | Blind spot |
|---|---|---|
| `smoke_pipeline.py` | does the stack run? | all of accuracy — it scans the photo it just indexed |
| `crossphoto_eval.py` | can it name a dog from an unseen photo? | the app: image pipeline, Storage, batch write, index calls, scan UI |
| `live_register_scan_loop_test.dart` | **does the loop work as a person would do it?** | nothing in the app path; slowest, and it writes real dogs |

The third is new this session and is what the owner actually asked for: register several dogs **through the real wizard**, then scan photos those dogs were never registered on, **through the real scan screen**, against the deployed service.

## What the app-driven loop actually found

Four dogs registered through the real wizard (3 photos each, all indexed — including **Barney, black-coated**, which could not have been registered at all two sessions ago), then **16 held-out photos scanned through the real scan screen**.

| Outcome | Count |
|---|---|
| Gate declined — no identification attempted | 3 |
| **Answered** | **13** |
| App named the correct dog | 11 |
| App named **no** dog | 1 |
| App named the **wrong** dog | 1 |

**Then each anomaly was checked against the service directly, and both were app-layer:**

- the no-dog photo → service returned **TEST Buddy 0.7408 `high`** (correct)
- the wrong-dog photo → service returned **TEST Champ 0.7085 `high`**, Buddy not in the top three (correct)

**So on the 13 scans that reached ranking, the recognition service was right 13/13. The app misrendered two of them.** That inverts where the risk sits on this project: the model has been the suspect all week, and on this evidence the presentation layer is the weaker half.

The wrong-dog case is filed as **[BUG-032](../bugs.md) (S2, open, not reproduced)** — re-running the identical photo matched correctly, so it is intermittent at ~1-in-16 and the mechanism is *not established*. It is filed at S2 despite being rare because the failure is a confident wrong identification, which is [R-001](../risks.md) and the single outcome this product cannot have. What it is *not*: a model error, and not BUG-026's fall-through, since Buddy was never among the returned candidates.

First-run methodology note, recorded because it nearly produced a wrong conclusion: the initial pass scanned **one** probe per dog, chosen as "last file alphabetically". For two of four dogs that happened to be a group photograph with the dog distant, both were gate-declined, and the run reported **2/4** — which reads as a 50% failure rate and is nothing of the sort. Widening to every held-out photo turned the same system into 11/13. **An accuracy number is only as good as the probe selection behind it**, and "last file alphabetically" is not a selection method.

The three gate declines were all honest and actionable: *"Too far away — get a bit closer so the dog fills more of the frame"*, with a Try-again card. The system declining to guess is the designed behaviour, and it is worth separating from failure in every count.

## The dev gallery now contains four synthetic dogs — this changes how scores read

`TEST Buddy 83149`, `TEST Champ 83149`, `TEST Commander 83149`, `TEST Barney 83149`, 3 photos each. **Dogs cannot be deleted** (`firestore.rules` — identities are archived, never removed), so they are permanent residents of `pawid-app-dev2`.

That matters beyond tidiness, because [ADR-0019](../../02-architecture/decisions/ADR-0019-background-normalized-banding.md) bands a score *against the field*: `indexSize` went 10 → 22, so the `high` bar is now genuinely harder to clear than it was for every measurement taken before today. A future session comparing today's scores to last week's is comparing across two different galleries. The names are greppable on purpose.

The harness now takes `--dart-define=RUN_ID=<id>` to re-run only the scan half, precisely so debugging a scan does not mean registering the same animal again — which would also quietly make the gallery *easier*, since a dog present twice has two chances to match.
