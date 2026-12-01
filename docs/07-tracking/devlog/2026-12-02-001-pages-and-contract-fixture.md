# Devlog 2026-12-02-001: Pages and the contract fixture

> **Purpose:** Records development session 001 of 2026-12-02 (PR #56).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0042](../../02-architecture/decisions/ADR-0042-teaching-on-by-default.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-01 to 2026-12-02 |
| **Session objective** | Make the public pages and policy 7.9 match the code, and have the rules suite check the app's own writes. |
| **Time spent** | a few hours |
| **Overall project progress** | unchanged until merged and deployed |

- `site/support.html` and `site/delete-account.html`: draft corrections, each deletion claim checked against the erase code. Marked as drafts, no date until release. A push does not publish them.
- Policy 7.9 (draft) follows PR #55 at 87ee643: the first-pick note comes back after a restore or reinstall, and an "off" that can't be saved lasts until Snoutbook closes or the person signs out. Clause 4.2 is unchanged.
- The note's mark is a file in the app's cache folder. A real backup and restore, and a direct phone-to-phone transfer, were not tried on a phone.
- `tools/fixtures/app_writes.json` holds the app's pick, none and review writes; the rules suite sends them. The Dart test that compares the file with the app's payloads goes with PR #55, which has `pickCreate`.
