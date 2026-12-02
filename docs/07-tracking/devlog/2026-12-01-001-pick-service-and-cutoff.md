# Devlog 2026-12-01-001: Pick the dog, service side, and the teaching cutoff

> **Purpose:** Records development session 001 of 2026-12-01 (work since 2026-11-30, PR #56).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0038](../../02-architecture/decisions/ADR-0038-pick-the-dog.md), [ADR-0040](../../02-architecture/decisions/ADR-0040-answers-without-opt-in.md), [ADR-0041](../../02-architecture/decisions/ADR-0041-cutoff-set-before-deploy.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-01 |
| **Session objective** | Service, rules and model side of "pick the dog" (round 6), and what the owner ruled on 2026-12-01. |
| **Time spent** | several sessions over two days |
| **Overall project progress** | unchanged until merged and deployed |
| **Confidence level** | Medium-high. CI is green (rules suite, purge and job tests); nothing is deployed, and no real Modal deploy ran |

## Tasks completed

- Area options (`pick=1`), the receipt, the rules, the spend guard and Mixed/unsure, as ADR-0038 and the docs in this PR say.
- The owner's rulings: answers without the opt-in stop teaching (ADR-0040), the expiry job is its own app, privacy wording (parts not approved are marked in `site/privacy.html`), the August copy is a link.
- Review fixes from PR #56, L6 and L8 included.
- `deploy/modal/check_cutoff.py`: a deploy is refused while `PLAIN_ANSWERS_CUTOFF` is unset or in the future (ADR-0041); it runs in the workflow, in `modal deploy` and in berry's `install.sh`.

## Evidence

- Modal job tests 111 passed, ai-service tests ran locally for the changed parts, ruff clean. `check_cutoff.py` exits 1 on the placeholder and 0 with today's date; with a December date the tests still pass.
- The bench, hosted-API page and training plan are outside the repo (`review/model-bench.md` in the team folder).

## Next session

1. Set the cutoff just before the deploy (DEPLOY.md), compare `count_answers.py` before and after. Deploy only on the owner's word.
2. The owner approves the texts listed in `review/policy-additions.md`; the 19.1 notice needs a decision.
3. Decide what happens to crops of old approved answers that were never learned.
