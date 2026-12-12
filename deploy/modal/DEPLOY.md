# The AI service on Modal

Since 2026-11-16 the dev AI service runs on [Modal](https://modal.com), workspace
`viraajrandhawa`, app `snoutbook-ai`, at `https://viraajrandhawa--snoutbook-ai.us-east.modal.run`.
Cloud Run stopped when the Google billing account closed, and Hugging Face Docker Spaces
need a paid PRO plan (a 402 on create), so the owner picked Modal.

Since sb34 (2026-12-11, [ADR-0053](../../docs/02-architecture/decisions/ADR-0053-modal-fallback-on-supabase.md))
it is **berry's fallback on Supabase**: `BACKEND=supabase`, the same database, storage, token
check and explicit-photo filter as berry. The app sends a request here when berry refuses,
times out or answers 5xx, photo uploads included. Cold start 17.8 s, warm requests 0.6-5.5 s
(measured 2026-12-11). While berry is down it costs $0.12 per warm hour: about half a cent
per burst of use (cold start plus 2 idle minutes), $2.85 a day at the very worst.

## The owner's rule: the card is never charged

The workspace has a card on file only to get the $30/month credit. The service may stop;
the card must not be charged. Three locks:

1. **Size.** One container at most (`max_containers=1`), 2 cores and 3 GiB, scale to zero
   after 2 idle minutes, 60 s per request. Warm, that is about $0.12/hour (Modal rates
   2026-11: $0.0473/core/h, $0.008/GiB/h), so $30 covers ~250 warm hours a month.
2. **`spend_guard`** (same app, hourly) reads this month's workspace billing summary and
   stops `snoutbook-ai` once `metered_cost` reaches $27 or `billed_cost` is above zero.
   It fails closed: a summary it still can't read after five tries in the same run (at most
   630 s) counts as over the line. If
   the stop itself fails, the run fails, so Modal emails the owner. Once stopped, the app
   stays stopped (the guard goes with it) until someone redeploys. `snoutbook-upkeep` is not
   stopped: it deletes what the privacy policy says is deleted and sends the report and
   signup emails (`report_alerts`, `purge_deleted` and `recount_scores` moved there from
   snoutbook-ai after the sb23 launch review), for cents a month. Before it stops the app
   the guard emails SIGNUPS_TO (else REPORTS_TO). The guard uses the
   Python SDK with a client built from the `snoutbook-guard` token
   (`modal.Client.from_credentials`), not the `modal` CLI: inside a container the CLI
   ignores `MODAL_TOKEN_ID`/`MODAL_TOKEN_SECRET` and acts as the container, which can't
   read billing ([BUG-043](../../docs/07-tracking/bugs.md#bug-043)). The decision is in
   `spend_guard.py` and tested in `test_spend_guard.py`.
   **When the guard trips**, berry's `snoutbook-modal-watch.timer` (hourly, a user unit of
   vortex; `deploy/berry/modal-watch/`) vpings Vortex once that month. It reads only
   `modal app list`, so the ntfy topic never leaves berry. Install once:
   `cp deploy/berry/modal-watch/snoutbook-modal-watch.{service,timer} ~/.config/systemd/user/ &&
   systemctl --user daemon-reload && systemctl --user enable --now snoutbook-modal-watch.timer`.
3. **Workspace spend limit** in the dashboard (Settings → Usage & Billing). Only the owner
   can set it; the CLI can't.

## Deploy

From GitHub: Actions → **Modal deploy** → Run workflow, on the branch to deploy
([`.github/workflows/modal-deploy.yml`](../../.github/workflows/modal-deploy.yml)). It runs
only when started by hand. It runs the Modal job tests, then the guard token check
(`modal run deploy/modal/guard_check.py`, below), and deploys only if both pass, then
checks `/v1/healthz`. It needs two repository secrets, a Modal token of the owner's
account (`modal token new`): `MODAL_TOKEN_ID` (`ak-...`) and `MODAL_TOKEN_SECRET`
(`as-...`), under Settings → Secrets and variables → Actions. The breed gate and
confirmation learning switches are inputs of the run.

By hand, from the repo root:

```bash
modal run deploy/modal/guard_check.py && modal deploy deploy/modal/snoutbook_ai.py \
  && modal deploy deploy/modal/snoutbook_upkeep.py
```

**snoutbook-ai first, then snoutbook-upkeep.** The workspace is on Modal's free tier,
which allows **5 scheduled functions across the whole workspace**, counted per deployed
app at deploy time. Today there are exactly 5: `spend_guard` in snoutbook-ai and the four
crons of snoutbook-upkeep. Deploying upkeep first, while the deployed snoutbook-ai still
held its old jobs, failed on 2026-12-09 with "reached limit of 5 scheduled functions";
deploying snoutbook-ai first drops jobs it no longer has. **A new cron must fit under 5
workspace-wide**: retire or merge one first (`test_the_workspace_has_at_most_5_crons`
counts them).

**Once, for the first deploy with [ADR-0040](../../docs/02-architecture/decisions/ADR-0040-answers-without-opt-in.md):**
set `PLAIN_ANSWERS_CUTOFF` in `ai-service/app/pipeline/confirmations.py` and in
`deploy/modal/expire_confirmations.py` (a test keeps them equal) to the current time (UTC),
commit, and deploy that one commit to berry and Modal straight away
([ADR-0041](../../docs/02-architecture/decisions/ADR-0041-cutoff-set-before-deploy.md)).
Approve no answer until both run it: what an old scanner learns in between leaves search
(nothing is deleted). Run `ai-service/scripts/count_answers.py` before and after. Set it
once and never move it. `deploy/modal/check_cutoff.py` refuses a deploy while it is the
placeholder or in the future; it runs in the workflow, in `modal deploy` and in berry's
`install.sh`.

The image is built from `ai-service/` (CPU torch, the same pinned requirements, weights
baked in).

Secrets (already created; `--force` to replace):
- `snoutbook-supabase` (sb34): `SUPABASE_URL`, `SUPABASE_DB_URL` (the session pooler URL berry
  uses), `SUPABASE_SERVICE_KEY`, `APNS_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, made from berry's
  files in `/srv/appdata/snoutbook-ai/supabase/` and `/srv/docker/.env` with
  `modal secret create snoutbook-supabase --from-json <0600 file> --force` (shred the file
  after). `serve()` writes the three secret values to files, as berry mounts them. Rotate
  it whenever berry's copies change.
- `snoutbook-firebase`: `FIREBASE_SA_JSON` = a JSON key for
  `snoutbook-ai-hf@pawid-app-dev2.iam.gserviceaccount.com`, which has only
  `roles/datastore.user`. Photos are inline in Firestore while Storage is unavailable
  (TD-BETA-PHOTO), so no Storage role is needed.
- `snoutbook-guard`: `MODAL_TOKEN_ID` / `MODAL_TOKEN_SECRET`, so the guard can read billing
  and stop the app. The token must belong to someone allowed to see the workspace's
  billing (the owner). The deploy workflow checks it with `guard_check.py`, which runs
  in a container with the real secret and reads billing the way the guard does; it fails,
  and nothing deploys, if the read fails or the month is already over the line. To check
  a token before storing it, from a computer, not a container:

  ```bash
  MODAL_TOKEN_ID=ak-... MODAL_TOKEN_SECRET=as-... modal billing summary --json
  ```

  It must print `metered_cost` and `billed_cost`. If it errors, make a new token
  (`modal token new`) and replace the secret
  (`modal secret create snoutbook-guard MODAL_TOKEN_ID=... MODAL_TOKEN_SECRET=... --force`);
  otherwise the guard fails closed and stops the app within the hour.
- `snoutbook-resend`: `RESEND_API_KEY` (send-only, domain snoutbook.in), `MAIL_FROM`
  (noreply@snoutbook.in), `REPORTS_TO` (reports@snoutbook.in), for `report_alerts`.

## If upkeep stops

`snoutbook-upkeep` deletes scan receipts every six hours; the privacy policy says about a
day. Modal emails the owner when a run fails. If it cannot run (the workspace's spend limit,
a stopped app), run it by hand every day until it does, with a Firestore key for the project
in `GOOGLE_APPLICATION_CREDENTIALS`, from `deploy/modal`:

```bash
python -c "import firebase_admin; from firebase_admin import firestore; \
from expire_confirmations import expire_confirmations as run; \
firebase_admin.initialize_app(options={'projectId': 'pawid-app-dev2'}); \
run(firestore.client(), dry_run=False)"
```

## Account leftovers

`account_leftovers` runs with the upkeep job (ADR-0043): `uploadedBy` on the photos of deleted
accounts, reports past the policy's year, ids in settled reports. It only counts until
`ACCOUNT_LEFTOVERS_LIVE = True`. Deploy, read the counts after the next run with
`modal app logs snoutbook-upkeep`, flip it in a reviewed commit, then publish policy 13. Any
number of "never settled" reports is worth a look before flipping: those would be deleted open.

## Report alerts

`report_alerts` runs every 30 minutes. It finds `reports/` from the last 3 days that have
no `reportAlerts/{id}` marker, sends one email listing them, then writes their markers.
It is a dry run (it logs the subject it would send) until `REPORT_ALERTS_LIVE = True`.
Flip that in a reviewed commit once snoutbook.in is verified in Resend. Markers need a
TTL policy, set once:

```bash
gcloud firestore fields ttls update expireAt --collection-group=reportAlerts \
  --enable-ttl --project=pawid-app-dev2
```

Test a send by hand: `modal run deploy/modal/snoutbook_upkeep.py::report_alerts` (a dry run
needs no Resend domain).

## Signup alerts

The same run emails new signups (`signup_alerts.py`): `users/` profiles created since the
watermark `ops/signup_alerts.since`, one email per run, to `SIGNUPS_TO` in
`snoutbook-resend` (else `REPORTS_TO`). The first run only sets the watermark. Off with
`SIGNUP_ALERTS_LIVE = False`. The email adds the sign-in method only if the service
account also has `roles/firebaseauth.viewer`.

Check it: `curl https://viraajrandhawa--snoutbook-ai.us-east.modal.run/v1/healthz`, and
`modal app logs snoutbook-ai`. The first request after the app has been idle waits for a
cold start (models load and the search index is rebuilt from Firestore).
