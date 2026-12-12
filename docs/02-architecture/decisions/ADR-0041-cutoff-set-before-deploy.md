# ADR-0041: The teaching cutoff is set just before the deploy, and a deploy without it is refused

> **Purpose:** Replaces how ADR-0040 sets its cutoff.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Supersedes in part:** [ADR-0040](ADR-0040-answers-without-opt-in.md) § 2 · **Related:** [Modal deploy](../../../deploy/modal/DEPLOY.md)

## Context

ADR-0040 § 2 sets the cutoff to a moment by which both scanners already run the new code, so it would be in the future when they are deployed. Nothing then stops the 2027-01-01 placeholder, or any other future date, from shipping unnoticed (General, 2026-12-01).

## Decision

`deploy/modal/check_cutoff.py` refuses a deploy when `PLAIN_ANSWERS_CUTOFF` is the placeholder, is in the future, is before the ruling of 2026-12-01, or differs between its two files. It runs in `modal-deploy.yml`, in `modal deploy` by hand and in berry's `install.sh`. The cutoff is therefore set to a moment just before the deploy. The rest of ADR-0040 stands.

## Consequences

- A plain answer that an old scanner learns between the cutoff and its own restart is left out of the gallery after it. Nothing is deleted: the vector and the crop stay stored. Keep that window short: no answer is approved in it, and `scripts/count_answers.py` is run before and after.
- Later deploys pass with the same cutoff. It is set once and never moved.
