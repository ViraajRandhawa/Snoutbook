# ADR-0039: A pick teaches Snoutbook only with the person's own opt-in

> **Purpose:** Records the opt-in that travels with a pick, what may be learned from a pick, and how long its crop is kept.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0036](ADR-0036-scan-confirmations.md) (learned photos; superseded in part, below) · [ADR-0037](ADR-0037-confirmations-admin-review.md) (review) · [ADR-0038](ADR-0038-pick-the-dog.md) (the pick; superseded in part, below) · [Data Model](../data-model.md#scanconfirmationsscanid)

## Context

Vortex, 2026-11-30: training on picked photos is an opt-in on the pick screen, off by default. A pick works the same with it off. ADR-0038 made every approved pick a learned photo and a training label.

## Decision

1. **The field.** A pick's `yes` may carry a top-level `trainingOk: true`. It is `true` or absent, never `false`, and absent means no. It is written at create only: nobody can add it or take it away afterwards, the reviewer included. A none and an "Is this <dog>?" answer (no `pick`) never carry it.
2. **What it decides.** A pick without it is never embedded, never joins a dog's learned photos and is never a training label. The service applies this where approved answers are read and again in the transaction that writes `learned` (`may_learn`). Meets, points, the streak, the review queue and the daily quota do not look at it.
3. **The crop.** Without the opt-in the crop is kept only so the pick can be checked. The write that approves such a pick must remove the crop, as a rejection always did (rules). With the opt-in an approval keeps it, as in ADR-0036. The 30-day auto-reject removes it either way.
4. **Superseded in part:** ADR-0036 § 4 (an approved "yes" becomes a learned photo) and ADR-0038's "a `yes` reviewed `approved` is a positive pair" now hold for a pick only with `trainingOk: true`.

Answers without a `pick` keep ADR-0036: an approved "yes" is learned. Builds that send them have no opt-in to show.

## Consequences

- **Deploy order:** rules and the service before the app that shows the opt-in. An older admin build cannot approve a pick without the opt-in (it keeps the crop, and the rules refuse that); it can still reject one.
- A labelled set is built with the same test as the service (`may_learn`), never with the status alone.
- Withdrawing the opt-in later means deleting the pick. The person may delete their own (ADR-0037).
