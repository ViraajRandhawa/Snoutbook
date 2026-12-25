# Restoring Snoutbook from a backup

**Not proven yet:**
- **Signing in with a password after a restore.** The password hashes are in the copy and come back unchanged. The rehearsal signs in with a one-time link, because nobody but the user knows a password.
- **A real new Supabase project.** The rehearsal uses the same Postgres image with the same limited rights, not a project at Supabase. The photos were uploaded to a stand-in for its storage only.

Rehearsed on 26 December 2026 with a real copy: 86 tables, 597 rows, 45 photos.

| Step | Measured |
|---|---|
| New copy (database, row counts, photos) | 24 to 54 s |
| Whole copy into an empty Postgres | 6 s |
| Our migrations, then the rows, into a stand-in for a new project | 11 s |
| Deleting again what people had deleted, and uploading 41 photos to a stand-in | 6 s |
| The whole rehearsal with all its checks | 37 to 61 s |

These times grow with the data. Making the new project, its settings and an app update take far longer than the restore, and nobody has timed them.

## What a copy holds, and what it doesn't

| In the copy | Not in the copy |
|---|---|
| All tables, with row security, functions and triggers | Sign-in sessions: everyone signs in again |
| Accounts: addresses, password hashes, Google and Apple links | Secrets: database password, service key, mail, push and Apple keys. They are in berry's own weekly backup |
| All photo files, and who owns them | Settings made in Supabase's dashboard: sign-in providers, redirect addresses, mail templates and mail server, rate limits |
| The list of scheduled jobs | Edge functions and their secrets. The code is in `supabase/functions` |

**How much can be lost:** everything since the newest copy. Normally that is up to 27 hours, because the job runs once a night between 02:15 and about 05:15. The alert rings at 36 hours. After a bad migration it is minutes, if a copy was taken just before it, so always take one:

```bash
python3 -I /srv/docker/ops/snoutbook-backup/supabase_backup.py nightly
```

## First, in every case

1. Stop what writes. On berry: `berry down snoutbook`, and `systemctl --user stop snoutbook-upkeep.timer snoutbook-waitlist-notify.timer`.
2. Stop the backup, so that it can't age out the copy you need: `sudo systemctl stop snoutbook-backup.timer snoutbook-backup-watch.timer`.
3. Choose the copy in `/srv/backups/snoutbook/supabase/db`: the newest from before the trouble. Times are UTC.
4. Choose the list of ids in `/srv/backups/snoutbook/supabase/ids`: **the last one from before the trouble**. People may have deleted accounts and dogs after the copy, and those must not come back. A list from after a data loss lacks everyone. The script refuses one that lacks more than a fifth.

berry gone too? Get a copy from Drive first (README.md, "Get one back").

## A: some rows were lost or damaged, the project still works

Don't restore over the live project. Put the copy in a throwaway Postgres, take out what is missing, and look at it before it goes back.

1. Take a copy of the project as it is now, too.
2. Start `supabase/postgres` (the version in `rehearse_restore.py`) on an `--internal` docker network and restore the chosen copy into it, as `rehearse_restore.py` does in `start` and `restore`.
3. Write the lost rows back in one transaction, by hand, for the tables concerned. Leave out every account, dog and photo that the list of ids lacks.

This way has no script: which rows, and how, depends on what happened. It has not been rehearsed.

## B: the project is gone, or can't be used any more

Making a project, and anything that costs money, is for the owner.

1. **New project** in the Mumbai region (`ap-south-1`), Postgres 17.
2. **Three files** in a new folder outside the repo, mode 700, files 600: `url`, `db-url` (session pooler, port 5432) and `service-key`.
3. **Migrations, up to the copy's own last one.** `restore_project.py` checks this and names both numbers. From a clean checkout: `supabase link`, then `supabase db push`. If the repo has newer migrations than the copy, move those files away first and push them after step 4.
4. **Rows, deletions, photos:**
   ```bash
   cd /srv/docker/ops/snoutbook-backup
   heavy-run -- python3 -I restore_project.py <folder from step 2> \
     /srv/backups/snoutbook/supabase/db/<copy> /srv/backups/snoutbook/supabase/ids/<list>
   ```
   It refuses the project berry uses now, and a project that already has accounts. It loads the rows with triggers off, so nobody gets a mail or a push for a row that only comes back. Then it deletes again what people had deleted, drops waiting pushes, and uploads the photos. If it stops after "rows loaded", run it again with `--go-on`.
5. **Look at the mail queues** before anything sends. Rows without `sent_at` in `welcome_emails`, `waitlist_emails`, `waitlist_invites` and `deletion_emails` go out as soon as berry runs. Some may have been sent after the copy was made.
6. **Dashboard settings** from the list above, and the edge functions with their secrets.
7. **berry:** the new `db-url` and `service-key` in `/srv/appdata/snoutbook-ai/supabase`, the new address as `SNOUTBOOK_SUPABASE_URL` in `/srv/docker/.env`, then `berry up snoutbook`. The Modal fallback has its own copies of these.
8. **The app** has the project's address and public key built in. Phones reach the new project only after an app update. The website (`site/account-link.js`, `site/android.js`, `site/vercel.json`) and two scripts on berry (`ops_bridge.py`, `waitlist_notify.py`) have the address written in too.
9. **Check:** sign in with a test account, open a dog with photos, scan one, delete a photo of your own.
10. Start the timers again, and take a new copy.

A dog whose main photo was deleted after the copy gets its oldest remaining photo as the main one, and no small picture until its owner chooses again.

## Rehearse it

Every few months, and after a change to these scripts. Nothing here touches the live project.

```bash
heavy-run -- python3 -I /srv/docker/ops/snoutbook-backup/rehearse_restore.py
heavy-run -- python3 -I deploy/berry/supabase-backup/rehearse_restore.py --new-project   # from a checkout of main
```
