# The AI service on Modal

Since 2026-11-16 the dev AI service runs on [Modal](https://modal.com), workspace
`viraajrandhawa`, app `snoutbook-ai`, at `https://viraajrandhawa--snoutbook-ai.us-east.modal.run`.
Cloud Run stopped when the Google billing account closed, and Hugging Face Docker Spaces
need a paid PRO plan (a 402 on create), so the owner picked Modal.

## The owner's rule: the card is never charged

The workspace has a card on file only to get the $30/month credit. The service may stop;
the card must not be charged. Three locks:

1. **Size.** One container at most (`max_containers=1`), 2 cores and 3 GiB, scale to zero
   after 2 idle minutes, 60 s per request. Warm, that is about $0.12/hour (Modal rates
   2026-11: $0.0473/core/h, $0.008/GiB/h), so $30 covers ~250 warm hours a month.
2. **`spend_guard`** (same app, hourly) reads `modal billing summary --json` and runs
   `modal app stop snoutbook-ai` once `metered_cost` reaches $20 or `billed_cost` is above
   zero. It fails closed: output it can't read counts as over the line. Once stopped, it
   stays stopped (the guard goes with it) until someone redeploys.
3. **Workspace spend limit** in the dashboard (Settings → Usage & Billing). Only the owner
   can set it; the CLI can't.

## Deploy

```bash
~/agent-teams/teams/Snoutbook/venv-modal/bin/modal deploy deploy/modal/snoutbook_ai.py
```

Run it from the repo root; the image is built from `ai-service/` (CPU torch, the same
pinned requirements, weights baked in).

Secrets (already created; `--force` to replace):
- `snoutbook-firebase`: `FIREBASE_SA_JSON` = a JSON key for
  `snoutbook-ai-hf@pawid-app-dev2.iam.gserviceaccount.com`, which has only
  `roles/datastore.user`. Photos are inline in Firestore while Storage is unavailable
  (TD-BETA-PHOTO), so no Storage role is needed.
- `snoutbook-guard`: `MODAL_TOKEN_ID` / `MODAL_TOKEN_SECRET`, so the guard can read billing
  and stop the app.
- `snoutbook-resend`: `RESEND_API_KEY` (send-only, domain snoutbook.in), `MAIL_FROM`
  (noreply@snoutbook.in), `REPORTS_TO` (reports@snoutbook.in), for `report_alerts`.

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

Test a send by hand: `modal run deploy/modal/snoutbook_ai.py::report_alerts` (a dry run
needs no Resend domain).

Check it: `curl https://viraajrandhawa--snoutbook-ai.us-east.modal.run/v1/healthz`, and
`modal app logs snoutbook-ai`. The first request after the app has been idle waits for a
cold start (models load and the search index is rebuilt from Firestore).
