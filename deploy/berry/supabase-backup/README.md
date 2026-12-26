# Snoutbook's backup on berry

Supabase's free plan has no backups (ADR-0049), so berry makes them. How a copy is made and when it counts as good is at the top of `supabase_backup.py`.

| What | When | Unit |
|---|---|---|
| New copy, checked, then copies over 13 days old and photo files no copy lists are deleted | Nightly from 02:15 while nobody plays or watches, by 05:15 or so in any case | `snoutbook-backup.service`, started by the idle gate |
| The newest good copy to Google Drive, encrypted first; copies there over 13 days old are deleted, past the trash | Right after the nightly copy | The same service |
| List of the live ids, and an alert when the newest good copy, here or on Drive, is over 36 hours old | Every hour | `snoutbook-backup-watch.timer` |

The newest good copy, here and on Drive, is never deleted, however old it is. By then the alert has been ringing for days.

A fresh copy by hand, for example before a migration that changes or deletes rows (about a minute):

```bash
python3 -I /srv/docker/ops/snoutbook-backup/supabase_backup.py nightly
```

**To restore, follow [RESTORE.md](RESTORE.md).**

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
sudo idle-gate disarm snoutbook-backup.service   # before the job file: a new one counts as queued and starts at once
cp snoutbook-backup.job /srv/docker/ops/idle-gate/jobs.d/
berry snap "snoutbook backup: nightly gated job and its alert"

sudo systemctl start snoutbook-backup-watch.service && journalctl -u snoutbook-backup-watch -n 5 --no-pager
sudo systemctl enable --now snoutbook-backup.timer snoutbook-backup-watch.timer
```

## The copy on Drive

It goes to `berry-backups/snoutbook` on the Drive berry already uses, one file a night, named by its date. berry can lock these files and can't open them: the opening key is kept off berry. **Until that key is saved somewhere else, the Drive copy can't be relied on.** If berry's card dies, the key dies with it.

Nothing goes to Drive while `/srv/backups/snoutbook/drive-recipient.txt` is missing. That file is the switch.

### Set it up

1. Make the two keys. This prints neither.
   ```bash
   sudo apt-get install -y age
   K=/srv/backups/snoutbook/drive-key
   sudo install -d -o vortex -g vortex -m 700 $K
   (umask 077; age-keygen -o $K/opening-key.txt 2>/dev/null; age-keygen -y $K/opening-key.txt > $K/recipient.txt)
   ```
2. The owner saves the opening key. Do this in your own SSH window, never inside a Claude session: whatever a session prints ends up in its log.
   ```bash
   cat /srv/backups/snoutbook/drive-key/opening-key.txt
   ```
   Copy the line that starts with `AGE-SECRET-KEY-` into your password manager, as "Snoutbook backup key". Close the window afterwards.
3. Check what you saved. Run this, paste the key **from the password manager**, press Enter, then Ctrl-D. It must say `SAME`.
   ```bash
   age-keygen -y | diff - /srv/backups/snoutbook/drive-key/recipient.txt && echo SAME
   ```
4. Only when the privacy policy names this copy: switch it on, and send the first one.
   ```bash
   sudo install -m 644 /srv/backups/snoutbook/drive-key/recipient.txt /srv/backups/snoutbook/drive-recipient.txt
   python3 -I /srv/docker/ops/snoutbook-backup/supabase_backup.py offsite
   ```
5. Only after step 3 said `SAME` and a copy from Drive was opened and restored once: take the opening key off berry.
   ```bash
   rm /srv/backups/snoutbook/drive-key/opening-key.txt
   ```

### Get one back

On any computer with rclone and age. Put the opening key in `key.txt` first.

```bash
umask 077; mkdir from-drive
rclone cat gdrive:berry-backups/snoutbook/2026-12-31 | age -d -i key.txt | tar -x -f - -C from-drive
```

`from-drive` now has the same `db`, `photos` and `ids` folders as berry. On berry, `BACKUP_DEST=$PWD/from-drive python3 -I /srv/docker/ops/snoutbook-backup/rehearse_restore.py` proves that it restores.

### Switch it off

`sudo rm /srv/backups/snoutbook/drive-recipient.txt`. What is on Drive stays there until it is deleted by hand.

## Remove

```bash
sudo systemctl disable --now snoutbook-backup.timer snoutbook-backup-watch.timer
rm /srv/docker/ops/idle-gate/jobs.d/snoutbook-backup.job
rm -r /srv/docker/ops/snoutbook-backup
berry snap "snoutbook backup: removed"
```

Then delete `/srv/backups/snoutbook/supabase` by hand if the copies should go too.
