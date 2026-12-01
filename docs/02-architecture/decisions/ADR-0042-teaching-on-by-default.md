# ADR-0042: Teaching is on by default, with an opt-out

> **Purpose:** Records that the app's teaching switch starts on, what turning it off does, and what it does not undo.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0039](ADR-0039-teaching-opt-in.md) (superseded in part, below) · [ADR-0040](ADR-0040-answers-without-opt-in.md) · [Data Model](../data-model.md#scanconfirmationsscanid)

## Context

ADR-0039 made the switch off by default. Vortex, 2026-12-01: teaching is automatically on and people can opt out, because otherwise there is no data.

## Decision

1. **Supersedes ADR-0039's "off by default"** and nothing else of it. `trainingOk: true` or absent, fixed at create, still decides what is learned and whether the crop is kept. No rule and no service code changes: both test `trainingOk is True` and neither assumes that a person chose it.
2. **The switch** ("Let my picks teach Snoutbook") starts on. It is on the pick screen, in the first-pick note and in Settings, and is stored per account on the phone. While the stored choice is not known the app sends no `trainingOk`.
3. **`trainingOk: true` means "the switch was on", not that the person chose it.** It is never described or counted as consent or agreement.
4. **Turning it off covers later picks only.** A pick made while it was on teaches when approved, also if it was still pending. Deleting the answer undoes it: the listener drops the vector and the crop goes with the document. Its registrant can do that under Learned photos, anyone else by email.
5. **Old answers do not teach** (ADR-0040): answers from builds without the switch never carry `trainingOk`.

## Consequences

- The choice does not follow the account: a new phone or a reinstall starts on again.
- A model trained on a crop would not forget it when the answer is deleted. None has been trained.
- The legal side, for the owner's decision, is in the team's `review/opt-out-risk.md`, outside the repo.
- The code and the tests keep the word "opt-in" for `trainingOk`.
