# Snoutbook's database alerts on the phone

`ops_bridge.py` reads the open alerts every 5 minutes and hands them to berry-alert. How it works is at the top of the script.

## Install

Run as vortex on berry, in this order.

1. Apply migration `20261225110000_read_ops_open.sql` and deploy the `ops-alert` edge function.
2. Get the script: the unit runs from `~/PawID`, so that checkout must be on a `main` that has this folder.
   ```bash
   git -C ~/PawID pull --ff-only && cd ~/PawID/deploy/berry/ops-bridge
   ```
3. Make the bridge its own key. This prints only the hash.
   ```bash
   (umask 077; openssl rand -hex 32 | tr -d '\n' > ~/.config/snoutbook-ops/bridge-key)
   sha256sum < ~/.config/snoutbook-ops/bridge-key | cut -d' ' -f1
   ```
4. Add the hash in the SQL editor. This key can only read alert titles.
   ```sql
   insert into public.ops_webhook_keys (name, key_hash, source, can_read)
   values ('bridge-2026-12', '<the hash>', 'bridge', true);
   ```
5. Add berry-alert's rules.
   ```bash
   berry snap "before: snoutbook ops bridge"
   cat rules.conf.add >> /srv/docker/ops/berry-alert/rules.conf
   berry-alert rule snoutbook-db:now:x && berry-alert rule snoutbook-bridge   # not "UNCLASSIFIED"
   berry snap "snoutbook ops bridge: rules for its alerts"
   ```
6. See what is open. All of it is pushed at the first real run, so close old alerts first.
   ```bash
   python3 -I ops_bridge.py --dry
   ```
7. Start it.
   ```bash
   cp snoutbook-ops-bridge.{service,timer} ~/.config/systemd/user/
   systemctl --user daemon-reload && systemctl --user enable --now snoutbook-ops-bridge.timer
   ```

Urgent alerts use berry-alert's level `now`: they ring at night and wake the on-call agent.

## Remove

`systemctl --user disable --now snoutbook-ops-bridge.timer`, then `delete from public.ops_webhook_keys where name = 'bridge-2026-12';`
