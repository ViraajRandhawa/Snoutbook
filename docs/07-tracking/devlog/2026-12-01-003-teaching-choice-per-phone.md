# Devlog 2026-12-01-003: The teaching choice stays on the phone

> **Purpose:** Records development session 003 of 2026-12-01 (PR #56).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0042](../../02-architecture/decisions/ADR-0042-teaching-on-by-default.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-01 |
| **Session objective** | Check the policy draft against the app's actual switch (PR #55, 17c04d7). |
| **Time spent** | under an hour |
| **Overall project progress** | unchanged until merged and deployed |

- The app keeps the choice on the phone, per account; an explicit "off" is stored, and an unknown choice sends no `trainingOk`.
- Policy 4.1(b) and 7.9 could be read as if an "off" followed the account. Reworded, still marked draft: the switch is on again on another phone or after a reinstall unless the phone's own backup restored the choice, and 4.1(b) speaks of picks made while the switch was on.
- Android Auto Backup is not turned off in the manifest, so a restore can bring the choice back. An old backup could restore "note seen" without a later "off". Not tested on a phone.
- No code or rules changed.
