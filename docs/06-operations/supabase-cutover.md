# Supabase cutover runbook

> **Purpose:** The steps that move the live app from Firebase to Supabase ([ADR-0049](../02-architecture/decisions/ADR-0049-supabase.md)), in order, with commands, checks and the rollback.
> **Class:** Stable · **Status:** Draft (not run yet)
> **Up:** [Index](../INDEX.md) · **Related:** [Deployment](deployment.md) · [Data model](../02-architecture/data-model.md) · [API spec](../02-architecture/api-spec.md) § POST /v1/migrate/claim

General runs it. The TestFlight build is Vortex's yes. Free plan only throughout: if any step asks for a card, an upgrade or an add-on, stop.

## What moves, and what does not

`python -m app.admin.supa.migrate` (in `ai-service/`) has four commands: `export` (Firestore to one JSON file, read-only), `plan` (counts only), `load` (one transaction into Postgres, photos to Storage first) and `verify` (counts plus a sha256 per table against the database).

- **Moves:** every person (as an `auth.users` row whose id is `uuid5(legacy namespace, "firebase:" + uid)`, with `raw_app_meta_data.legacy_uid`), profiles, consents, dogs, photos (inline JPEGs go to the `dog-photos` bucket as `<dogId>/<photoId>.jpg`, and embeddings stay), map pins, comments, scores, meets, adds, scan confirmations, dog-board days, reports, alerts, blocks, breeds and scan receipts.
- **Does not move:** `pendingMeets`, `confirmQuota` and `pushLimits` (they expire within a day), `pushTokens` (FCM tokens mean nothing to APNs, so a device registers again), and draft photos.
- **Rows that point at something missing** (a comment on a deleted dog) are dropped and listed under `skipped` in the plan.
- The load runs with `session_replication_role = replica`, so `created_at` and the counters are kept as they were. It then checks every foreign key itself, and the count and hash of every table. Any mismatch rolls the whole load back.
- **Running it again is safe.** It upserts on primary keys, and a second run gives identical output (dry run, 2026-12-09).

## How people get their accounts back

| Who | How |
|---|---|
| Apple / Google | Given the Firebase Auth export, the loader pre-creates their `auth.identities` row (same provider `sub`), so their first Supabase sign-in lands on the migrated account. |
| Email (App Review, testers) | Pre-created with the email. Vortex sets the App Review password again; anyone else resets theirs by email. |
| Guests, and anyone without the Auth export | The cutover build still carries `firebase_auth`. On first launch it reads the Firebase ID token, signs in to Supabase anonymously and calls `POST /v1/migrate/claim`. The service checks the token against Google's public certificates, and `claim_legacy_account` moves every row of that legacy uid to the new user in one transaction. A placeholder with its own sign-in identity answers 409 `SIGN_IN_INSTEAD`. |

The claim works only before the new account is used. A guest who registered dogs on the new build before claiming loses its single-row tables (profile, consents, score) to the legacy ones; the claim deletes the new copies first.

## Before the window

1. Phases 1–3 are merged. The Supabase project is live but unused.
   - Project: ref `lyjpasohztmhrnvsmomr`, region ap-south-1 (Mumbai), on the free plan with no add-ons. A free plan has nothing to bill, so it has no spend cap to keep on.
   - Migrations 0100–1100 are applied (0100–0900 on 2026-12-09, 1000 photo edit and 1100 push registration on 2026-12-10) and recorded in `supabase_migrations.schema_migrations`, as `supabase db push` would. All 120 pgTAP tests pass there against real pgTAP; every test rolls back.
   - Auth on 2026-12-09:
     - Site URL `https://snoutbook.in`, with the redirect `com.snoutbook.app://login-callback` allowed.
     - Email sign-up is on, without confirmation (see § Email confirmation).
     - Anonymous sign-in is off since 2026-12-10 ([ADR-0050](../02-architecture/decisions/ADR-0050-no-guests-one-account.md)).
     - Apple is on, native only, with client id `com.snoutbook.app`. It needs no secret.
   - **Google is on (2026-12-10).** The Web OAuth client (Vortex) is the file `google-oauth`. Its redirect URI is `https://lyjpasohztmhrnvsmomr.supabase.co/auth/v1/callback`. `/auth/v1/authorize?provider=google` sends the user on to Google.
   - **Email goes through Resend** (custom SMTP, set 2026-12-09): `smtp.resend.com:465`, user `resend`, the `resend-key` file as the password, sender "Snoutbook" `<no-reply@snoutbook.in>`. The email rate limit is 30 an hour (it was 2 with the built-in mailer). A real password-reset email was sent to Vortex's address on 2026-12-09, and the test user was deleted afterwards.
   - **A free project pauses after a week without use.** Restarting it is free (dashboard → Restore). Check it is running the day before the window.
2. Secrets are files under `/srv/appdata/snoutbook-ai/supabase/` (mode 600, owner vortex). Nothing is printed.
   - `service-key`: the legacy service_role JWT.
   - `anon-key` and `publishable-key`: public, for the app.
   - `secret-key`: kept, but unused.
   - `db-url`: the session pooler on port 5432. The database password was set through the Management API, and that file is its only copy. To change it, reset it in the dashboard and rewrite the file.
   - `apns.p8` and `ids.env`: the APNs key, Key ID and Team ID. Apple accepted them on 2026-12-09: both its production and sandbox servers answered `BadDeviceToken` to a made-up token, which means everything else was valid.
   - `resend-key`: the send-only Resend key (Vortex, 2026-12-09). It is Supabase's SMTP password and the key for the upkeep mail.
   - `/srv/docker/.env` already has `SNOUTBOOK_SUPABASE_URL`, `SNOUTBOOK_APNS_KEY_ID`, `SNOUTBOOK_APNS_TEAM_ID`, `SNOUTBOOK_MAIL_FROM` (`noreply@snoutbook.in`) and `SNOUTBOOK_REPORTS_TO` (`reports@snoutbook.in`), the same as Modal's `snoutbook-resend`. They do nothing until `compose.supabase.yaml` is added.
   - GitHub has the variable `SUPABASE_URL` and the secret `SUPABASE_ANON_KEY`. They are used by `ios-testflight.yml` with `backend=supabase`.
3. **Dry run** into a throwaway Postgres on berry (`postgres:16-alpine` with the auth stub, under `heavy-run`), or into a Supabase branch:
   ```sh
   cd ai-service
   ../../venv-modal/bin/python -m app.admin.supa.migrate export --sa /srv/appdata/snoutbook-ai/firebase-sa.json --out $D/export.json
   python -m app.admin.supa.migrate plan   --in $D/export.json
   python -m app.admin.supa.migrate load   --in $D/export.json --dsn-env SB_TEST_DSN --storage-dir $D/photos
   python -m app.admin.supa.migrate verify --in $D/export.json --dsn-env SB_TEST_DSN
   ```
   `$D` is under `/srv/backups/`, never `/tmp`, in a mode 700 folder: the export is personal data. Load twice and `cmp` the outputs. Done 2026-12-09 on the live export, with no mismatches:

   | profiles | consents | dogs | photos | pins | comments | scores | meets | adds | confirmations |
   |---|---|---|---|---|---|---|---|---|---|
   | 28 | 9 | 10 | 26 | 10 | 1 | 5 | 1 | 8 | 6 |

   That made 29 auth users and 0 skipped rows.
4. Vortex okays the TestFlight build. Upload it, but do not announce it.
   - Build it with the TestFlight workflow's `backend: supabase` input, which adds `BACKEND=supabase`, `SUPABASE_URL` and `SUPABASE_ANON_KEY`, and with the same `env` as the testers' current build: the claim reads the Firebase account of that project. `CLAIM_FIREBASE` defaults to on; since 2026-12-25 the release workflows pass `false`, because a started Firebase sends Google the phone's notification token.
   - The AI service's `FIREBASE_PROJECT_ID` must be that same project, because the claim checks the old token's audience against it.
   - The Supabase build has no Modal fallback (`EnvConfig.resolve`). Its AI URL must be berry's (`ENV=dev`, or `AI_BASE_URL`): prod's default is the closed Cloud Run.
   - In the app (`lib/data/supabase/legacy_claim.dart`), on first launch:
     - An old guest is signed in anonymously and claimed before the first screen.
     - An Apple, Google or email account gets a note on the sign-in screen naming that sign-in, and the claim runs when they sign in.
     - Signing in another way when the old account has its own identity fails the sign-in with "This phone's Snoutbook account used Apple…".
     - Offline or a server error: the claim tries again on the next launch.
5. Legal text: [the drafts](store-submission/supabase-legal-drafts.md) go live in the same hour as window step 3, not before.

## Build day, in order

There is one build, and it is the Supabase one (Vortex, 2026-12-09: "build when supabase is ready we will only build once"). Do the steps in this order. Each `(V)` needs Vortex; the rest are done on berry.

**The day before**
1. #86 is merged into `build/round7` and its checks are green, including `analyze + test`. The `pubspec.lock` committed is the one CI resolves: the `pubspec-lock` artifact of the `analyze + test` job.
2. The Supabase project is running, not paused. `apply_hosted` shows no pending migration (0100–1100) and the hosted pgTAP passes.
3. **The rules deploy is unblocked (2026-12-10).** The berry service account has Firebase Rules Admin and Firebase Authentication Admin. The read-only Firestore rules are deployed from the `snoutbook-ai` container's account (release `cloud.firestore`) at window step 1, and not before.
   - **Don't deploy #83's storage rules before the cutover.** They would break uploads in the live build 2831.
   - If the deploy fails anyway, the fallback is to tell testers to stop writing for the window. Without read-only rules, anything an old build writes after the final export is lost.
4. **The Firebase Auth export** is `/srv/appdata/snoutbook-ai/supabase/firebase-users.json` (mode 600, it holds emails). It is a raw Identity Toolkit `batchGet` with 38 users. Pass it to `plan`, `load` and `verify` as `--auth-export`.
   - Apple (3) and Google (4) users get their own identities, so their first Supabase sign-in lands on the migrated account. The 30 guests come back through the claim.
   - The one email user kept the address, but not the password: the loader leaves Firebase's hash behind. (Supabase *can* check it: GoTrue reads a `$fbscrypt$` hash, proved on the hosted project on 2026-12-10 with a throwaway user; the hash needs `accounts:batchGet` and the project's hash config. That account was deleted on 2026-12-10 by Vortex's order, so nothing was imported.) An email user sets a new password with "Forgot password", which is sent through Resend.
   - The dry run on 2026-12-10 loaded 38 users and 8 identities, reloaded identically, and verified clean.

**On the day (idle gate: no Minecraft players, no Jellyfin viewers, load < 8)**

5. Rebuild berry's image from `build/round7`: run `deploy/berry/install.sh`, which takes the heavy lock and also copies `compose.supabase.yaml`.
   - The stack is still started with `compose.yaml` alone, so it keeps running `BACKEND=firebase`.
   - Check `/v1/healthz`.
6. **Dispatch the build.** Run `ios-testflight.yml` on ref `build/round7` with these inputs:

   | Input | Value |
   |---|---|
   | `env` | `dev` |
   | `backend` | `supabase` |
   | `upload` | `true` |
   | `shots` | `false` |

   - `env` is `dev` because the testers' build is `dev`: its AI URL is berry's, and the claim reads that Firebase project.
   - Let it process in App Store Connect, and **don't announce it**.
   - If it fails to compile, the cause is most likely `ios/Runner/ApnsPlugin.swift`, since no PR job compiles iOS.
7. The window, steps 1–3 below:
   - read-only rules;
   - final export, `load` and `verify` into the hosted project;
   - berry switches to the override.

   Run these commands, with `berry snap` before and after:
   ```sh
   cd /srv/docker/snoutbook
   ln -s compose.supabase.yaml compose.override.yaml
   berry recreate snoutbook
   ```
   - Don't use `COMPOSE_FILE`: `snoutbook/.env` is a link to the shared `/srv/docker/.env`, which every stack reads.
   - Plain `docker compose` picks up `compose.override.yaml` on its own. `berry`'s `dc()` adds it too when it exists (since 2026-12-10). `install.sh` doesn't touch it.

   Then check `/v1/healthz`: `indexSize` must equal the number of photos with an embedding.
8. Turn on upkeep, then stop Modal's:
   ```sh
   sudo cp deploy/berry/supabase-upkeep/snoutbook-upkeep.{service,timer} /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now snoutbook-upkeep.timer
   modal app stop snoutbook-upkeep
   ```
   - `UPKEEP_LIVE` stays false (`SNOUTBOOK_UPKEEP_LIVE` in `/srv/docker/.env`) until one dry report reads right.
   - pg_cron already runs the change log, the daily sweep and expiring confirmations.
9. **Smoke test on one iPhone (V):** install the build, sign in (the claim runs), and turn on "your dog was scanned".
   - Check that a `push_devices` row appears for that user.
   - Scan that dog from a second account, and the push arrives from berry through APNs.
   - Also check: a scan, registering a dog, adding and removing a photo (minimum 2, maximum 5), a comment, and the board.
10. **(V)** Publish the legal text ([drafts](store-submission/supabase-legal-drafts.md)), then announce the build (window step 5).
11. Once testers have moved: `modal app stop snoutbook-ai`.

The rollback stays as below.

## The window (about 15 minutes at today's size)

Write a deploy-log row for each step.

1. **Firestore goes read-only.** This is the one change to live rules.
   ```sh
   python3 deploy/migrate/readonly_rules.py firestore.rules > firestore.readonly.rules
   ```
   The script keeps every read exactly as it is and turns every write into `if false` (`check()` asserts this). Deploy it with `firebase deploy --only firestore:rules` from a copy of `firebase.json` that points at the read-only file. Old builds keep reading, and their writes fail with the usual "couldn't save".
2. **Final export, then load into the hosted project.** Use the same commands with `--dsn-file /srv/appdata/snoutbook-ai/supabase/db-url --supabase-url https://lyjpasohztmhrnvsmomr.supabase.co --service-key-file /srv/appdata/snoutbook-ai/supabase/service-key` in place of the local DSN and `--storage-dir`. Then run `verify`.
   - Keep the final export at `/srv/backups/snoutbook/firebase-final/` (mode 700).
   - Pass `--auth-export /srv/appdata/snoutbook-ai/supabase/firebase-users.json` (build day step 4). Take a fresh copy the same way if people signed up since 2026-12-10.
3. **Flip the AI service.**
   - Set `BACKEND=supabase` by adding `deploy/berry/compose.supabase.yaml` to the compose files, and set `SNOUTBOOK_SUPABASE_URL` in `/srv/docker/.env` (`berry snap` before and after).
   - Restart the service. The index is built on start: the load did not feed `change_log`, so only a restart sees the migrated photos.
   - Check `GET /v1/healthz`: `indexSize` should be the number of photos with an embedding (24 in the dry run, 25 at cutover).
4. **Retire the Modal apps.**
   - `modal app stop snoutbook-upkeep`: pg_cron and the berry `supabase-upkeep` timer take over. Leave `UPKEEP_LIVE=false` until the first dry report looks right.
   - `modal app stop snoutbook-ai`: the fallback reads Firestore, and only old builds still call it. Stop it once the new build is announced, or at the latest with the rules rollback window closing.
   - Publish the privacy policy ([drafts](store-submission/supabase-legal-drafts.md) § 1).
5. **Announce the build** to testers.

**Never run `load` again once the new build is live.** It would write over rows people have changed since. Fix anything later with SQL, on purpose.

## Rollback (within 30 days)

1. Deploy the normal rules again (reads and writes). The release pointed at ruleset `c612206b-7425-48f3-a263-7f33914b3fd7` before cutover; that ruleset is the live source, which has fewer write checks than the repo's `firestore.rules`.
2. Set the AI service back to `BACKEND=firebase`: `rm /srv/docker/snoutbook/compose.override.yaml && berry recreate snoutbook` (`berry snap` before and after).
3. Start the Modal upkeep schedules again, and point testers at the previous build.

Writes made on Supabase in the meantime are not copied back, so decide quickly.

## After 30 days (needs Vortex)

- Archive the final Firestore export on berry and delete the Firebase data.
- Vortex detaches billing and deletes the GCP projects.
- The next build drops `firebase_auth`, `POST /v1/migrate/claim` is removed, and the placeholders nobody claimed can be deleted (`raw_app_meta_data ? 'legacy_uid'` and `is_anonymous`).

## Email confirmation and the account-link page

[ADR-0050](../02-architecture/decisions/ADR-0050-no-guests-one-account.md). Run from the repo root. The token is read from its file and never printed.

**A. After `site/` is deployed** (fixes password reset; safe with any build):

```bash
python3 -c 'import json; t=lambda n: open(f"supabase/templates/{n}.html").read(); print(json.dumps({"password_min_length": 8, "mailer_templates_confirmation_content": t("confirmation"), "mailer_templates_recovery_content": t("recovery")}))' |
  curl -sf -o /dev/null -X PATCH https://api.supabase.com/v1/projects/lyjpasohztmhrnvsmomr/config/auth \
    -H "Authorization: Bearer $(cat /srv/appdata/snoutbook-ai/supabase-pat)" -H "Content-Type: application/json" -d @- && echo ok
```

**B. Once the build that says "Check your email" is approved:**

```bash
curl -sf -o /dev/null -X PATCH https://api.supabase.com/v1/projects/lyjpasohztmhrnvsmomr/config/auth \
  -H "Authorization: Bearer $(cat /srv/appdata/snoutbook-ai/supabase-pat)" -H "Content-Type: application/json" \
  -d '{"mailer_autoconfirm": false}' && echo ok
```

Duplicate addresses (none on 2026-12-10), from `ai-service/`: `python -m app.admin.supa.merge --dsn-file <db url file>`.

## Branded emails and the welcome email

All emails come from one layout, `ai-service/app/mail/`. `supabase/templates/*.html` are generated: edit `layout.py` or `messages.py`, then `cd ai-service && python3 -m app.mail.build` (a test fails if they drift). `--preview DIR` writes every email as HTML and text. Supabase Auth sends HTML only (it has no setting for a text part); the welcome has both.

The welcome is queued by a trigger on `auth.users` (`welcome_emails`, one row per account) and sent by the AI service (`app/admin/supa/welcome.py`), at most 30 an hour and 80 a day. Sender `Snoutbook <no-reply@snoutbook.in>`, replies to support@.

Mail DNS, read on 2026-12-10: DKIM at `resend._domainkey`, SPF on `send.snoutbook.in` (Resend's return path), DMARC `p=none`. **Apple private-relay addresses** only receive from senders registered in the Apple developer account (Certificates, Identifiers & Profiles > Services > Sign in with Apple for Email Communication): `snoutbook.in` and `no-reply@snoutbook.in`.

**Order.** Run from the repo root, after the PR is merged.

1. Deploy `site/` (the account page learns the new link types; privacy names account emails).
2. **PATCH C**, subjects, templates and sender name (replaces PATCH A's templates):

```bash
(cd ai-service && python3 -m app.mail.build --patch) |
  curl -sf -o /dev/null -X PATCH https://api.supabase.com/v1/projects/lyjpasohztmhrnvsmomr/config/auth \
    -H "Authorization: Bearer $(cat /srv/appdata/snoutbook-ai/supabase-pat)" -H "Content-Type: application/json" -d @- && echo ok
```

3. Apply `supabase/migrations/20261210000300_welcome_emails.sql`.
4. Put `SNOUTBOOK_WELCOME_EMAILS=true` in `/srv/docker/.env` and rebuild and restart `snoutbook-ai` with both compose files.
5. A preview to one address, then everyone who already had an account:

```bash
docker exec snoutbook-ai python -m app.admin.supa.welcome preview <address>
docker exec snoutbook-ai python -m app.admin.supa.welcome backfill          # counts only
docker exec snoutbook-ai python -m app.admin.supa.welcome backfill --send   # the service sends them
docker exec snoutbook-ai python -m app.admin.supa.welcome status
```

The Android waitlist email (the beta waitlist at snoutbook.in/android) uses the same sender:

1. Apply `supabase/migrations/20261217300000_waitlist_emails.sql` **before** the deploy, because the sender's limit counts both queues. The migration also queues everyone already on the list, so each of them gets the email once.
2. Put `SNOUTBOOK_WAITLIST_EMAILS=true` in `/srv/docker/.env` and rebuild and restart `snoutbook-ai` with both compose files.
3. `preview-waitlist <address>` sends one sample and records nothing. `status` shows both queues.

The Play test invite (the closed test's opt-in link, to every waitlist address that went into a CSV for Play's tester list; [play-store-runbook.md § 6.2](store-submission/play-store-runbook.md#62-closed-testing--the-14-day-clock)) uses it too:

1. Apply `supabase/migrations/20261218120000_waitlist_invites.sql` **before** the deploy, because the sender's limit counts all three queues.
2. When the test is open, put `SNOUTBOOK_PLAY_OPTIN_URL=https://play.google.com/apps/testing/com.snoutbook.app` and `SNOUTBOOK_PLAY_INVITES=true` in `/srv/docker/.env` and rebuild and restart `snoutbook-ai` with both compose files. The service refuses any other kind of link and logs `invite: not started`.
3. `preview-invite <address>` sends one sample. Only `invite-waitlist --send` queues invites, after each confirmed upload; `export-waitlist` and `invite-waitlist` are in the runbook. A bad link makes only `preview-invite` and `invite-waitlist` exit 2; the other jobs say `invite: skipped` and run.

Welcome, invite and waitlist mail share `WELCOME_PER_HOUR` (30), in that order. An address that got the invite is not sent the confirmation. Sign-up confirmations come first: Resend's free plan takes 100 emails a UTC day, and ours stop once all mail of that day, Auth's included, reaches `WELCOME_PER_DAY` (60). What is queued goes out after the next midnight UTC (05:30 in India). The mail that an account was deleted may go up to 80. `status` shows the day's count.
