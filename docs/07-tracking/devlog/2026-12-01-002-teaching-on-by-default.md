# Devlog 2026-12-01-002: Teaching on by default

> **Purpose:** Records development session 002 of 2026-12-01 (PR #56).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0042](../../02-architecture/decisions/ADR-0042-teaching-on-by-default.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-01 |
| **Session objective** | Make the policy draft and the docs say what the build does now that teaching is on by default. |
| **Time spent** | about two hours |
| **Overall project progress** | unchanged until merged and deployed |
| **Confidence level** | Medium. Texts only, no code or rules changed. The owner has not seen the new policy lines |

## Tasks completed

- Privacy policy sections 3 and 4.1 and clauses 7.9, 7.11 and 7.12: on unless turned off, where to turn it off, that it covers later picks only, and what removal does and does not undo. The new lines are marked as drafts. The markers on the wording the owner approved today are gone.
- ADR-0042, the decision log, the data model line.
- Docs that said the 25 November policy was not live: listing copy, App Store 1.0 audit, owner tasks, dashboard.

## Evidence

- Read: the rules, `may_learn`, the learned stamp, the listener, the expiry job and the app's `mayTeach` test only `trainingOk is True`. A deleted answer drops its vector in the listener, and the rebuild reads only stored answers.

## Next session

1. The owner reads the marked lines in `site/privacy.html` and `review/opt-out-risk.md`.
2. Policy clause 4.2 still names consent at sign-up as the basis; the owner decides whether that fits a switch that starts on.
