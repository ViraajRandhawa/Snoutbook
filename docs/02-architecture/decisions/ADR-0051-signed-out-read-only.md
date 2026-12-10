# ADR-0051: Signed-out people can look, not touch

> **Purpose:** Records what somebody without an account can see and do.
> **Class:** Permanent · **Status:** Accepted · **Amends:** [ADR-0050](ADR-0050-no-guests-one-account.md) (the sign-in wall; there is still no guest account)
> **Up:** [ADR Index](README.md) · **Related:** `supabase/migrations/20261210000400_anon_read.sql` · `app/lib/features/auth/presentation/account_sheet.dart`

## Context

Vortex, 2026-12-10: "let's make it so that signed out people can like have read only access to the app in a way but to add data to the app you need to have an account." App Review guideline 5.1.1(v) asks the same.

## Decision

1. **Signed out, the app opens on the map** with the normal tabs: map, near you, dog pages and photos, comments, the pack board and dog board.
2. **Writing opens a sheet**, "Create an account to …" (Apple, Google, email, then the 18+ question). The page underneath stays, and the action carries on where it can.
3. **Reads are row level security for `anon`**, narrower than for users: pins, comments and dog-board rows of visible dogs only, board rows with points, and the display name only of people with a visible dog. No write grant of any kind; `supabase/tests/10_anon_read.sql` lists every table `anon` may read.
4. **Scanning needs an account.** A scan runs on one Raspberry Pi that also serves other things, falls over to Modal, which bills, and every limit in the service is per account. A limit per IP is no substitute behind Indian carriers' shared addresses: loose enough not to block neighbours, it is loose enough to abuse.
5. **The Firebase backend keeps its wall** (frozen).

## Consequences

- Comments, names and the board are now public, so the Privacy Policy says so and signed-in people get the in-app notice (policy date 2026-12-10).
- The migration must be applied before the build ships; without it the signed-out map and comments fail.
- Anyone can read these tables with the app's publishable key, without the app.
