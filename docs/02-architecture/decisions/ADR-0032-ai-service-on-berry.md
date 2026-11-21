# ADR-0032: The AI service runs on berry first, with Modal as the fallback; both are caches of Firestore kept in step by a listener

> **Purpose:** Records how the scan service runs on berry (the Raspberry Pi that also hosts the Minecraft server) as the primary backend with Modal behind it, how the two never disagree about which dogs exist, how the app picks one, how the Minecraft server is protected, and how the Pi is exposed and given credentials.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md) (AI on Modal) · [ADR-0007](ADR-0007-faiss-firestore-canonical.md) (Firestore canonical, FAISS derived) · [ADR-0029](ADR-0029-scan-area-breed-first.md) (archived dogs never match) · [ADR-0031](ADR-0031-pack-board.md) (pack board) · [API spec](../api-spec.md) · [TD-004](../../07-tracking/tech-debt.md)

## Context

Round 4 (2026-11-21). Vortex: "Make a docker container for Snoutbook on the pi and try putting the backend AI stuff on there ... the raspberry pi be the primary scanning source but if this source fails we go to modal, that way modal prices remain low too." He also said "keep it on Modal right now" for every other backend decision, so Modal keeps all scheduled jobs (`spend_guard`, `purge_deleted`, `recount_scores`) and stays a complete service on its own.

What is true today (build/round3 at 9f26133):

- **Firestore is the only store.** A photo's vector lives on its document (`dogs/{dogId}/photos/{photoId}.embedding`, tagged `embeddingModelId`), and a dog's status, area cell and breed live on `dogs/{dogId}`. The board (meets, adds, scores) is written straight to Firestore by the service (ADR-0031). No backend holds state that is not a copy of Firestore.
- **Each container keeps its own FAISS index and dog meta in memory.** It reads everything at boot (`rebuild_index`) and again whenever the copy is older than `INDEX_TTL_SECONDS` = 120 when a scan arrives (`_reconcile_index`, BUG-010). `POST .../index` writes the vector to Firestore and adds it to the serving container only; `DELETE /v1/dogs/{dogId}/index` likewise only clears the serving container.
- So two Modal containers can already disagree for up to 120 s. A second, always-on backend makes this worse in two ways: a dog registered through Modal would be missing on the Pi for up to 2 minutes (the README asks for seconds), and an always-on Pi re-reading every 120 s would spend the free Firestore quota. With ~30 photos and their dogs, a rebuild reads ~60 documents, so 720 rebuilds a day cost ~43,000 of the 50,000 free daily reads, and that grows with every dog.
- **Modal runs** `cpu=2.0, memory=3072`, `scaledown_window=120`. A cold start measured 15.5 s (ADR-0024). It uses the dev project `pawid-app-dev2` and the `snoutbook-firebase` secret (Firestore + Storage service account).
- **The app** has one base URL (`EnvConfig.aiBaseUrl`, `app/lib/core/env/app_env.dart`, set at build time). `AiClient.warmUp()` pings `GET /v1/healthz` at most every 90 s while the camera is open, and a `503 WARMING_UP` is retried after 3, 5 and 8 s.
- **berry:** 4 cores, 7.8 GB RAM, about 2 GB available while agents run. It hosts the live Minecraft (Paper) server, which crashed on 2026-10-26 when ungated work starved the SD card. Load is published by the idle gate (`/run/idle-gate/status.json`: `players`, `viewers`, `state`). `cloudflared` already runs as a host service (`--protocol http2`, token in `/etc/cloudflared/token`) and serves the `*.starberry.site` hostnames.

## Decision

### (a) The index: both backends are caches of Firestore, kept in step by a realtime listener

- **Firestore stays the only truth** (ADR-0007). Neither backend owns any data, so there is no state that could split. The only thing that can differ is how fresh each cache is.
- **Each warm process holds two Firestore listeners** (`on_snapshot`): one on the `photos` collection group filtered by `embeddingModelId == ACTIVE_EMBEDDER`, and one on `dogs`. The first snapshot is the boot read, which already happens today. After it, Firestore pushes only the changes:
  - a photo added or changed goes into FAISS;
  - a photo removed comes out;
  - a dog's `status`, area or breed changes update `_dog_meta`, so archiving or deleting takes a dog out of matching on both backends.

  The listeners apply changes under the index lock.
- **Freshness:** a dog indexed through either backend can be matched through the other once Firestore delivers the change, which is about a second. A cold Modal container still reads everything at boot, so it is never staler than that.
- **Cost:** Firestore bills one read per changed document plus the first snapshot. The Pi's steady state is a few reads per registration, not 43,000 a day.
- **The TTL rebuild stays as a safety net**, controlled by new settings:
  - `INDEX_LISTEN=true` (berry): while both listeners are alive, the full rebuild runs every `INDEX_LISTEN_TTL_SECONDS`, 21,600 s (6 h). Modal keeps `INDEX_LISTEN=false` and its 120 s TTL: its containers scale to zero, so a listener would only add a full read per cold start.
  - The Firestore client resumes recoverable stream errors by itself and closes a listener for good on the rest, with no error callback. The service reads that closed state; while a listener is closed it rebuilds on the 120 s `INDEX_TTL_SECONDS` and reopens the listeners at most every `INDEX_LISTEN_RETRY_SECONDS` (60). The pre-ADR behaviour is therefore the floor, never worse.
- **`/v1/healthz` gains `indexSyncedAt`** (time of the last applied snapshot) and `indexMode` (`listen` | `ttl`), so a stale cache is visible.
- **Reads are counted** (General's note): a listener's first snapshot reads every matching document, and so does every reconnect. `/v1/healthz` `reads` gives `listenStarts`, `fullReads` (rebuilds plus first snapshots), `docsRead` (documents delivered to the callbacks plus documents a rebuild read) and `changesApplied` since the process started, and each listener start and first snapshot is logged. That is how daily use is checked against the free tier's 50,000 reads. The counts are approximate: a resume the client handles internally shows only as the documents it re-delivers.
- **The in-memory parts of today's routes stay:** `POST .../index` adds to the serving process at once, and `DELETE .../index` clears it at once. The listener brings the other backend in step.
- **Both backends must run the same models.** Vectors are filtered by `embeddingModelId`, so a Pi with a different embedder would silently see an empty gallery.
  - The Pi image is built from the same commit as the Modal deploy, with the same `ACTIVE_*` and `PIPELINE_VERSION` values. Those values move out of `deploy/modal/snoutbook_ai.py` into one shared env file that both read.
  - `berry doctor` gains a check that the Pi's `/v1/healthz` `modelIds` match that file.
- **Repeat requests do no harm**, because the app may resend a request to Modal after the Pi timed out:
  - `index` writes a document keyed by `photoId`;
  - the DELETEs are idempotent;
  - a meet repeated for the same person and dog earns nothing (ADR-0031).

  So a request processed by both backends changes nothing.
- **Known, accepted:** the per-uid rate limiter is per process, so a person could get up to twice the limit across the two backends. It is a stub today (`RATE_LIMIT_PER_UID`) and stays one.

### (b) The app: Pi first with a short timeout, Modal on any failure, choice cached

The app's AI config moves from one URL to two, both set at build time:

- `AI_BASE_URL` is the primary: `https://ai.snoutbook.in`.
- `AI_FALLBACK_URL` is Modal, today's URL.

A build without `AI_FALLBACK_URL` behaves exactly as today. Old builds keep talking to Modal only.

A small `AiBackendChooser` (in `app/lib/core/env/`, used by `AiClient` for every route) decides:

1. **Health, cached.** `warmUp()` pings the Pi's `/v1/healthz` with a 1.5 s timeout:
   - a 200 caches "Pi up" for 60 s;
   - anything else (timeout, network error, 5xx, the Pi's own 503) caches "Pi down" for 60 s, or for `Retry-After` when present, and warms Modal instead.

   While the Pi is up, Modal is never pinged, so it stays asleep. That is the saving.
2. **Each request goes to the cached choice.** Requests sent to the Pi use a 2 s connect timeout and a total timeout set from the measured Pi p95 plus a margin (no higher than 10 s; the build step measures it).
3. **Fallback.** On a connect error, timeout, any 5xx, or a 503 from the Pi, the client marks the Pi down and sends the same request to Modal once, with today's warming backoffs. A 4xx is a real answer and is not retried elsewhere: 422 means no dog or a quality rejection; 401 refreshes the token as today, against the same backend; 403 and 404 are final.
4. **Worst case:** the first scan after the Pi fails costs the Pi timeout plus a Modal cold start (≤ 10 s + ~15 s). Scans after that go straight to Modal until the cached "down" expires.
5. **No remote switch is needed:**
   - stopping the container makes every app fall back within one request;
   - `AI_DRAIN=true` on the Pi makes it answer 503 to everything, `/v1/healthz` included, for planned work;
   - if the tunnel or berry's network is down, that is just another connection error.

`app/lib/core/env/*` is owned by Snoutbook 7 (the round 4 seam). Snoutbook 4's privacy and support links go through me.

### (c) Protecting the Minecraft server

The Pi serves scans only when it can spare the cycles. Otherwise it says so with a 503, and the app goes to Modal. The limits come in three layers.

**Container limits (compose):**

| Setting | Value | Why |
|---|---|---|
| `cpus` | `2.0` | The same as Modal, and at most half the Pi. Paper's main thread needs one whole core. |
| `cpu_shares` | `256` | A quarter of the default weight. When cores are contended, Minecraft and Jellyfin win. |
| `OMP_NUM_THREADS`, `torch.set_num_threads` | `2` | Matches the cap. No thread storm. |
| process priority | the entrypoint runs `nice -n 10` | Belt and braces. |
| `mem_limit` | `1100m`: the measured peak, 834 MB, + 25 % (never above `1800m`); `memswap_limit` the same, so no swap on the SD card | |
| `oom_score_adj` | `500` | If the host runs out of memory, this container dies before Minecraft. earlyoom already guards the host. |
| `pids_limit` | `256` | |

**Load shedding, done in the service** (`SHED_ENABLED=true` on berry only): the scan, breed and index routes run their pipeline call in a worker thread behind a semaphore of `SHED_MAX_INFLIGHT` (1). Until now they ran on the event loop, which blocked it, so waiting requests sat unseen in the socket backlog and nothing could count them. A request gets `503 SERVER_BUSY` with `Retry-After: 60` and `detail.reason` when any of these hold.

- A scan is already running and `SHED_MAX_QUEUED` (1) more are waiting (`queue_full`). On four cores a second CPU-bound scan only slows both down.
- `/run/idle-gate/status.json` (bind-mounted read-only) says `players > 0` and the host's 1-minute load average (`os.getloadavg()` is host-wide inside the container) is above `SHED_LOAD_WITH_PLAYERS`, `4.5` (`load_with_players`).
- The load average is above `SHED_LOAD`, `6.0`, whoever is on (`load`).
- Memory pressure (`/proc/pressure/memory`, `some avg10`) is above `SHED_MEM_PSI`, default `10` (`memory`).

If `status.json` is missing or unreadable, players count as **present**: the cautious reading. Its age is not checked: the gate rewrites it only when something changes, so it is routinely minutes or hours old on a quiet box (measured 2026-11-21; an age rule would have made every quiet hour count as players present). A dead idle gate is `berry doctor`'s job. `/v1/healthz` applies the same rules and answers the same 503, which is how the app's cached choice learns early; `healthz.load` shows the queue and how many requests each rule refused. `AI_DRAIN=true` answers `503 DRAINING` to every route, healthz included. The load thresholds are set from the measured Minecraft TPS under a scan burst (§ Measurements): the queue cap is the guard that matters, and load only sheds a box that is already overloaded. Shedding and draining log at INFO, since a shedding Pi answers the docker healthcheck with a 503 every minute.

**SD-card discipline:**

- the model weights are baked into the image;
- `HF_HUB_OFFLINE=1`, so nothing downloads at runtime;
- the root filesystem is read-only, with a `tmpfs` at `/tmp`;
- logging uses the `local` driver at `max-size 10m`, `max-file 2`, and the service logs only at INFO;
- no volume is written.

Building the image (1.35 GB measured, arm64 CPU torch wheels) is heavy disk work. berry's direct path to PyPI's CDN ran at 1.6 kB/s on 2026-11-21 (Cloudflare 9 MB/s) and failed two builds, so `deploy/berry/install.sh` sends the build's HTTPS through WARP's loopback SOCKS port via a stdlib CONNECT bridge (`connect_proxy.py`, 4 MB/s), for the build only; `BUILD_DIRECT=1` skips it.

- it runs under `flock /run/lock/berry-heavy.lock` while the load is below 8;
- it waits for the idle gate to say `idle`, so nobody is on Minecraft or watching Jellyfin;
- it only starts when `agent-team status` shows ≥ 1.8 GB available.

Test output goes under `/srv/backups/tmp-test`.

**What gets measured before any app change** (in the build step, numbers reported to General):

- cold start;
- p50/p95 scan latency, Pi against Modal, interleaved, at least 20 of each;
- the container's peak RSS, which sets `mem_limit`;
- Minecraft TPS during a burst of scans with a fake player load (`/run/idle-gate-fake-players`).

If TPS drops, the shed thresholds go down before anything else changes.

### Measurements (2026-11-21, berry, image `a7825b5`)

Tools: `deploy/berry/bench.py` (scans are `source=gallery`, which earns no meet, so nothing is written), `deploy/berry/mc_tps.py` (Paper's read-only `mspt`/`tps` through the local Wings API, every 10 s, with load and PSI). Raw JSON in `/srv/backups/tmp-test/snoutbook-ai/` on berry.

| What | Result |
|---|---|
| Cold start, container start → app ready | 44.7 s and 36.2 s: models 31.4 s, index rebuild 3.7 s (30 photos) |
| Startup Firestore reads | 78 docs (`fullReads` 3: the rebuild plus the two listeners' first snapshots) |
| Peak memory (cgroup `memory.peak`) | 693 MB at startup, 834 MB after the latency run and the burst |

**Latency, Pi vs Modal dev, interleaved, order alternating each round** (ms, successful scans only; 8 Wikimedia Commons Indian dog photos for the no-match path, 3 indexed dev dogs for the match path; one Commons photo is gate-rejected with 422 on both sides):

| Path | Pi p50 | Pi p95 | Modal p50 | Modal p95 |
|---|---|---|---|---|
| No match (21 of 24 each) | 3007 | 3247 | 2693 | 3694 |
| Match (12 of 12 each) | 2865 | 3404 | 2321 | 2626 |

The match path is not slower than the no-match path. The Pi is 0.3–0.5 s slower at p50 and steadier at p95 on the no-match path.

**Minecraft under a scan burst.** A fake player was set (`/run/idle-gate-fake-players`), so the idle gate stopped BlueMap and the other gated jobs as in a real session; a watchdog checked for real players every 10 s and would have stopped the test. Three clients scanned back to back for 180 s, so one scan was always running and the rest queued:

| Phase | TPS (1 min) | mspt avg, worst 5 s | worst tick | load1 | cpu PSI max |
|---|---|---|---|---|---|
| Baseline, no scans | 20.0 | 3.3 ms | 25 ms | 0.8–2.7 | 12 |
| Burst, shedding off (container used 1.76 cores) | 20.0 | 4.8 ms | 39 ms | 0.7–3.7 | 17 |
| Burst, shedding on at the draft thresholds (2.5 / 3.5) | 20.0 | 5.2 ms | 24 ms | 1.7–3.2 | 26 |
| Cooldown | 20.0 | 3.2 ms | 14 ms | 1.3–2.4 | 9 |

No tick reached 50 ms. The draft thresholds shed nearly every scan (13 of the run's requests got through) without anything to protect: with nobody on, berry's own load is 0.7–3.5. So `SHED_LOAD_WITH_PLAYERS` is `4.5` (above the burst's 3.7) and `SHED_LOAD` is `6.0` (1.5× the cores); the queue cap stays at 1 + 1, and memory PSI stayed below 1 throughout, so `10` stays.

**Caveat:** a fake player adds no chunk or entity load, so this measured the scan's cost against an idle world. A real evening session should be sampled with `mc_tps.py` the first time scans and players overlap; if mspt rises, the thresholds go down.

### (d) Exposure: the existing cloudflared tunnel, nothing new open

- **Stack:** `/srv/docker/snoutbook/compose.yaml`, driven by `berry` like `media` and `pterodactyl`. It is added to `berry`'s stack list after `media`, with a backup of `berry` taken first.
- **Port:** the container publishes only `127.0.0.1:8095`, which is free today. No LAN port, no change to `berry-firewall`.
- **Hostname:** General adds `ai.snoutbook.in → http://127.0.0.1:8095` to the existing remotely-managed tunnel. Agents never touch Cloudflare or GoDaddy. Until the domain resolves, `snoutbook-ai.starberry.site` on the same tunnel is acceptable for dev builds only and is removed afterwards. No release build ever ships with it.
- **Limits:** Cloudflare's free proxy limits (100 MB body, 100 s timeout) are far above a scan (a ≤ 1280 px JPEG, seconds). The tunnel already runs over `http2` because of berry's nightly UDP blackouts, and when it drops, the app's fallback covers it.
- **Auth is unchanged:** `AUTH_ENABLED=true`, Firebase ID tokens verified on every route but `/v1/healthz`, exactly as on Modal.
- **Dashboard:** the container appears in berry's dashboard as a normal container. It is not routed through anything else.

### (e) Secrets: a separate key for the dev service account, kept out of git

- **What the Pi needs** is the same Firestore access as Modal's `snoutbook-firebase` secret, on `pawid-app-dev2` only (photos are read from their inline copy, so no Storage role). Today every backend uses the dev project. Prod (`pawid-app-prod2`) gets its own key and its own decision when prod goes live.
- **Its own key:** a separate service account, `snoutbook-ai-pi@pawid-app-dev2.iam.gserviceaccount.com`, with `roles/datastore.user` only (the same role as Modal's), so the Pi's key can be revoked without breaking Modal. Key id `17d93490`. The file lives at `/srv/appdata/snoutbook-ai/firebase-sa.json`, owned `vortex:vortex` (uid 1000), mode `600`, in a `700` directory. **The container runs as uid 1000** so it can read the key; the file is never made wider. It is mounted read-only and pointed to by `GOOGLE_APPLICATION_CREDENTIALS`. If the service ever needs another role, that is General's call.
- **Where it never goes:** it is never in the image, in git or in `/srv/docker`, which holds definitions only. The weekly encrypted backup (`berry-crypt:`) carries it, like the other `appdata` secrets.
- **Nothing else needed:** no other secret. Token verification uses Google's public keys, the tunnel token is already on the host, and Modal's secrets stay where they are.

## Consequences

- **Modal's bill falls to the fallback share:** scans the Pi sheds or misses, plus the scheduled jobs. Modal stays a full, deployable service, so losing berry costs latency, not function.
- **Freshness goes from ≤ 120 s to about a second on every warm process,** Modal included. This also fixes the round 3 gap where `DELETE .../index` cleared only one container.
- **The service gains a background thread and a long-lived Firestore stream per process.** Tests cover it with the fake store (add, remove, a dog status change, and a listener error falling back to TTL).
- **There are now two deploy targets.** Every model or pipeline change ships to both from one commit, the shared env file is the single source of `ACTIVE_*`, and `berry doctor` catches a mismatch.
- **berry carries a ~0.7–0.85 GB resident service** (measured, capped at 1100m). With agents running it is close to what is available, so the container is not started until the measured peak fits.
- **A scan on a busy evening goes to Modal.** That is by design: Minecraft wins.

## Alternatives considered

- **Pi as the only writer, with Modal reading from it.** Rejected: Modal is the fallback for exactly the moments berry is unreachable.
- **A TTL of a few seconds instead of a listener.** Rejected: a full read every few seconds from an always-on process costs hundreds of thousands of reads a day, far past the free tier.
- **A shared vector store** (a hosted vector database, or Firestore vector search). Rejected for now: it adds a paid or new service, and with tens of photos an in-memory index plus a listener is simpler. Revisit with TD-004 if the gallery reaches tens of thousands.
- **Remote Config to switch backends.** Not needed: a health check plus `AI_DRAIN` already gives an instant, per-request switch, with no new dependency.
- **Pinning the container to cores (`cpuset`).** Rejected: it would starve the container while those cores sit idle, and it cannot keep Minecraft off them. A CPU-time cap plus a low weight is the better fit.
