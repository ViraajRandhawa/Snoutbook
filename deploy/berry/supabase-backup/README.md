# Snoutbook's backup on berry

Supabase's free plan has no backups (ADR-0049), so berry makes them. How a copy is made and when it counts as good is at the top of `supabase_backup.py`.

| What | When | Unit |
|---|---|---|
| New copy, checked, then copies over 13 days old and photo files no copy lists are deleted | Nightly from 02:15 while nobody plays or watches, by 05:15 or so in any case | `snoutbook-backup.service`, started by the idle gate |
| List of the live ids, and an alert when the newest good copy is over 36 hours old | Every hour | `snoutbook-backup-watch.timer` |

The newest good copy is never deleted, however old it is. By then the alert has been ringing for days.

A fresh copy by hand, for example before a migration that changes or deletes rows (about a minute):

```bash
python3 -I ~/PawID/deploy/berry/supabase-backup/supabase_backup.py nightly
```

Prove that the newest copy can be restored (under a minute, in a throwaway Postgres that can't reach the project):

```bash
heavy-run -- python3 -I ~/PawID/deploy/berry/supabase-backup/rehearse_restore.py
```

## Install

As vortex on berry. `~/PawID` must be on a `main` that has this folder.

```bash
git -C ~/PawID pull --ff-only && cd ~/PawID/deploy/berry/supabase-backup
sudo install -d -o vortex -g vortex -m 700 /srv/backups/snoutbook/supabase
docker pull postgres:17-alpine

berry snap "before: snoutbook backup"
cat rules.conf.add >> /srv/docker/ops/berry-alert/rules.conf
berry-alert rule snoutbook-backup          # not "UNCLASSIFIED"
sudo cp snoutbook-backup.service snoutbook-backup.timer snoutbook-backup-watch.service snoutbook-backup-watch.timer /etc/systemd/system/
sudo systemctl daemon-reload
cp snoutbook-backup.job /srv/docker/ops/idle-gate/jobs.d/
berry snap "snoutbook backup: nightly gated job and its alert"

sudo systemctl start snoutbook-backup-watch.service && journalctl -u snoutbook-backup-watch -n 5 --no-pager
sudo systemctl enable --now snoutbook-backup.timer snoutbook-backup-watch.timer
```

## Remove

```bash
sudo systemctl disable --now snoutbook-backup.timer snoutbook-backup-watch.timer
rm /srv/docker/ops/idle-gate/jobs.d/snoutbook-backup.job
```

Then delete `/srv/backups/snoutbook/supabase` by hand if the copies should go too.
