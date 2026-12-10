# Devlog 2026-12-10-003: Supabase migration audit

> **Purpose:** Records development session 003 of 2026-12-10 (sb27: a systematic check of what the move to Supabase could have broken, after #91's two bugs).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [Cutover devlog](2026-12-10-001-supabase-cutover.md), [Cutover runbook](../../06-operations/supabase-cutover.md), [ADR-0049](../../02-architecture/decisions/ADR-0049-supabase.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-10 |
| **Session objective** | Vortex: "do a better check ... find and resolve more problems like this that might be happening because of the migration." |
| **Time spent** | one agent session |
| **Overall project progress** | Round 7: on Supabase since 07:45 IST; three more faults found and fixed on `fix/migration-audit` |

## Found and fixed

| # | Problem | Who it hit | Fix | Proof |
|---|---|---|---|---|
| 1 | **`POST /v1/migrate/claim` answered 500 on every call.** `Claimer.claim` indexed the result of `Db.one`, which is already a scalar (`TypeError: 'int' object is not subscriptable`). The route tests used a fake claimer, so the real one never ran. | Every first launch of the Supabase build by a Firebase user (2 hits in `docker logs snoutbook-ai`, 02:2x UTC). The app reads a 500 as "later" and retries on every launch. A user who signs in with a *different* provider than before should get 409 "use your earlier sign-in" and instead lands in a new, empty account. | `claim.py`: drop the `[0]`. | The route tests now run the real `Claimer` over a stand-in with `Db.one`'s contract: 3 failures on the old code, all pass on the new. A new real-Postgres test runs the claim SQL through `Claimer` (guest moved, idempotent 0, unknown 0, own sign-in -1). |
| 2 | **The Python-against-real-Postgres tests never ran anywhere.** `test_supabase_pg.py` and the load tests in `test_supabase_migrate.py` skip without `SB_TEST_DSN`, and no workflow set it. Fault 1 hid there. | Nobody directly; it let fault 1 through. | `db.yml` installs `requirements-dev.txt` and runs those files against the local Supabase stack it already starts. It also triggers on `ai-service/app/admin/supa/**` and `app/api/migrate.py`. | The CI run of this PR. |
| 3 | **The live index got embeddings rounded to 6 digits.** The hosted server prints floats with `extra_float_digits = 0` (cutover devlog), and `store.py` read `real[]` as text in its three index reads. `check()` had been fixed at the cutover; the runtime had not. | Matching, negligibly: on hosted, 742 of 768 values per vector differed, by up to 5e-7, and the worst cosine similarity to the exact vector was 0.99999999999924. | The three reads use `embedding::float8[]`. | A new pg test sets `extra_float_digits = 0` and needs exact float32 values back. A read-only run of the fixed store on hosted returned all 25 vectors exactly. |
| 4 | **The runbook and the loader said GoTrue can't check Firebase's scrypt.** It can: GoTrue v2.199 (hosted) reads `$fbscrypt$v=1,n=..,r=..,p=1,ss=..,sk=..$salt$hash`. | Nobody now. The one email/password account was deleted by Vortex's order of 2026-12-10, along with the guests. | Corrected the runbook (the bullet 'The one email user …') and the `auth_from_identitytoolkit` docstring. | A throwaway user on hosted, given a hash built with the project's hash config, signed in (200), was refused a wrong password (400) and refreshed (200). |

**Not fixed here, already owned:** "Forgot password" on Supabase sends a link that lands on the snoutbook.in homepage, with tokens in the fragment and no page to set a password. It is fixed by sb28's #92 (`site/account-link` and the recovery template, runbook § Email confirmation, step A).

## Checked and sound

- **Auth columns:** before the guests were deleted, all token text columns were `''` (#91), and aud, role and instance_id were right. A GoTrue-made throwaway matched the loaded columns. Refresh rotation works. Unconfirmed email is refused (`mailer_allow_unverified_email_sign_ins=false`). Migrated Apple and Google identities sign in as their placeholder, and the claim then returns 0.
- **RLS:** read as anon, the owner of 5 dogs, another migrated user and a brand-new user, in a read-only transaction. Dogs, photos, map pins, scores and comments are visible as designed. Consents, push rows, adds and meets are own-only. Service-only tables refuse. A new user sees no confirmations.
- **SECURITY DEFINER RPCs callable by anon (advisor WARN):** all 10 refuse a caller who is not signed in (`sign in first` / `not your dog` / `admins only` / `cannot link`) or return nothing. Revoking EXECUTE from anon would break the policies that call `dog_visible` and `owns_dog`, so they are left as they are.
- **Storage:** `owner_id` is NULL on all 27 migrated objects. No app flow needs it. The client deletes only its own new drafts (which have an owner). A registered dog's photo is removed by the ai-service with the service key. The daily cap counts only the last day. Public URLs serve the bytes.
- **Realtime:** the `supabase_realtime` publication holds all 7 tables the app watches (dogs, dog_photos, map_pins, comments, blocks, scores, scan_confirmations).
- **Data parity:** `migrate verify` on hosted, against the final export, matches the cutover run. Every data table has the same rows, the same hash and no orphans. Profiles (7 of 28) and consents (6 of 9) are short only by the ordered deletion of 33 guest and test accounts (orders.log, sb28).
- **Text semantics:** the only range or prefix query is `map_pins_between` (fixed in #91, guarded by `supabase/tests/06_map_prefix.sql`). Every other order has an id tiebreak or sorts single lowercase words.
- **Hosted logs, 00:00–now UTC:** edge 400s only on 3 token requests at 02:23–02:25; 1 invalid refresh token; the 2 known NULL-token errors; no storage or realtime errors. **Upkeep** on berry: every pass clean (all zero).

## Minor, for a later look

- `profiles.legacy_uid` (the old Firebase uid) can be read by every signed-in user. It is not enough to claim an account (that needs a Firebase ID token).
- At 02:40 the app unsubscribed many push cells (204 each), then got one 401 at the end, apparently after signing out. One `push_cells` row may outlive the session.
- The advisors' hygiene items: `search_path` on 17 functions, `(select auth.uid())` in policies, indexes on `dog_photos.uploaded_by` and `scan_receipts.uid`. None changes behaviour at this size.

## Hosted writes

No lasting writes, and no migration or UPDATE of real rows.
- **The auth probe**, twice: one throwaway user was created with the Auth admin API, its own `encrypted_password` and `email_confirmed_at` were set by `UPDATE auth.users … WHERE id = <throwaway>` (1 row each time), and the user was deleted in `finally`. `auth.users` was back to its count before each run (one row in, the same row out); the throwaways' emails were made-up addresses on a reserved test domain.
- **Rolled back:** the probes of storage deletion and the SECURITY DEFINER RPCs. They ran in transactions that were read-only or forced to roll back, and changed nothing. Storage refuses deletion through SQL in any case (`protect_objects_delete`).

## Needs

- **Deploy:** faults 1 and 3 are in `ai-service`: rebuild `snoutbook-ai` on berry after the merge. No app build is needed.
- **Vortex:** no email/password account is left, so the App Review demo account must be made again (runbook table, "Email (App Review, testers)").
