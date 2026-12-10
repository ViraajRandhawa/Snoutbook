# Devlog 2026-12-10-005: Signed out, read only

> **Purpose:** Records development session 005 of 2026-12-10 (sb28 part 3).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0051](../../02-architecture/decisions/ADR-0051-signed-out-read-only.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-10 |
| **Session objective** | Vortex: signed-out people get read-only access |
| **Overall project progress** | Round 7: a PR into `build/round7`, after #94 |

## Done

- One long-lived router; the account sheet; gates on scan, add dog, comment, report and block.
- Migration `20261210000400_anon_read.sql` and `supabase/tests/10_anon_read.sql`. Not applied to hosted.
- Privacy Policy and the in-app notice say what is public; store notes updated.

## Next

- General: apply the migration, deploy `site/`, then build.
