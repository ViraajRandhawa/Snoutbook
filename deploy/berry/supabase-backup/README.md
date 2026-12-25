# Snoutbook's backup on berry

Supabase's free plan has no backups (ADR-0049), so berry makes them. How a copy is made and when it counts as good is at the top of `supabase_backup.py`.

| What | When | Unit |
|---|---|---|
| New copy, checked, then copies over 13 days old and photo files no copy lists are deleted | Nightly from 02:15 while nobody plays or watches, by 05:15 or so in any case | `snoutbook-backup.service`, started by the idle gate |
| List of the live ids, and an alert when the newest good copy is over 36 hours old | Every hour | `snoutbook-backup-watch.timer` |

The newest good copy is never deleted, however old it is. By then the alert has been ringing for days.

A fresh copy by hand, for example before a migration that changes or deletes rows (about a minute):

```bash
python3 -I /srv/docker/ops/snoutbook-backup/supabase_backup.py nightly
```

Prove that the newest copy can be restored (under a minute, in a throwaway Postgres that can't reach the project):

```bash
heavy-run -- python3 -I /srv/docker/ops/snoutbook-backup/rehearse_restore.py
```

## Install

As vortex on berry. The job reads the database password, so it runs from its own copy and never from `~/PawID`, where anyone may switch a branch. The copy is taken from `main` as it is on GitHub, whatever `~/PawID` has checked out, and `COMMIT` says which one it was.

```bash
berry snap "before: snoutbook backup"
D=/srv/docker/ops/snoutbook-backup
git -C ~/PawID fetch origin main
rm -rf "$D.new" && mkdir "$D.new"
git -C ~/PawID archive origin/main:deploy/berry/supabase-backup | tar -x -C "$D.new"
git -C ~/PawID rev-parse origin/main > "$D.new/COMMIT"
rm -rf "$D" && mv "$D.new" "$D" && cd "$D"
berry snap "snoutbook backup: scripts from $(cut -c1-8 COMMIT)"
```

That block alone is also the update after a change here. If a unit changed, copy it again as below. The first time, go on with:

```bash
sudo install -d -o vortex -g vortex -m 700 /srv/backups/snoutbook/supabase
docker pull postgres:17-alpine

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
rm -r /srv/docker/ops/snoutbook-backup
berry snap "snoutbook backup: removed"
```

Then delete `/srv/backups/snoutbook/supabase` by hand if the copies should go too.
