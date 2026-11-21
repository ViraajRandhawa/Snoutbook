# ADR-0034: Scans come first on berry, except while someone streams on Jellyfin

> **Purpose:** Records why the berry AI service stopped yielding its CPU to Minecraft, and how it still yields to a Jellyfin stream.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0032](ADR-0032-ai-service-on-berry.md) (the service on berry; its § (c) CPU limits and the players shed rule are superseded here, its memory limits stand) · [API Spec § errors](../api-spec.md)

## Context

Round 5, from Vortex: can Pi scans be faster? His real scan took 4.6 s: breed 1245 ms, embed 2165 ms, search 983 ms. Relayed by General, his ruling:

> Snoutbook scans now take priority over everything on berry, Minecraft included, except active Jellyfin streaming. This replaces the "MC has priority" line.

[ADR-0032](ADR-0032-ai-service-on-berry.md) § (c) was built the other way round: at most two cores, CPU weight 256, `nice 10`, two torch threads, and a 503 when anyone was on Minecraft and the load was over 4.5.

What the 4.6 s was made of (measured 2026-11-21):

- **Search, 983 ms.** In listener mode the 6 h safety-net rebuild ran inline, inside the first scan after it fell due. The container had started 6.9 h before that scan, and its startup rebuild took 1290 ms. Every other scan reads nothing from Firestore.
- **Breed and embed.** That evening berry's swap was full and its load was 40 to 70 (many agent sessions, plus Minecraft). Under those conditions the stages ran at nice 10 and weight 256 on two threads, so they got what was left.

## Decision

### (a) The safety-net rebuild runs off the scan path

When the listener is alive and the index is older than `INDEX_LISTEN_TTL_SECONDS`, the scan starts the rebuild on a background thread and searches the index it has. One rebuild at a time, and a failure waits `INDEX_LISTEN_RETRY_SECONDS` before the next try. Without a listener (Modal) the short-TTL rebuild stays inline, as before.

### (b) CPU by who is streaming

Streaming is the idle gate's `status.json` field `viewers` (idle browsers are already left out), read at most every 15 s. **A missing or unreadable file means nobody is streaming.**

| | Nobody streaming | Someone streaming |
|---|---|---|
| Torch threads per stage (`SCAN_THREADS` / `SCAN_THREADS_STREAMING`) | 4 | 2 |
| Breed and embed (`SCAN_PARALLEL`) | side by side | one after the other |
| Shed on load (`SHED_LOAD_WITH_VIEWERS`) | no | above 4.5 |

Container settings (compose):

| Setting | ADR-0032 | Now |
|---|---|---|
| `cpus` | `2.0` | no cap (four cores) |
| `cpu_shares` | `256` | `4096` (the default is 1024) |
| `nice` | 10 | none |
| `OMP_NUM_THREADS` | 2 | 4; the app sets the count per scan in each thread that runs a model |
| `mem_limit` = `memswap_limit` | `1100m` | unchanged |
| `oom_score_adj` | `500` | unchanged |

The weight is static, so while someone streams the scan still wins a contended core. The app's own drop to two threads, one stage at a time, is what leaves Jellyfin the other two cores, together with the load shed. Changing the weight live would need a host helper running `docker update`. That was not worth a privileged helper.

The shed rules are otherwise unchanged: `queue_full`, `load` (above 6.0, whoever is on), `memory` (PSI above 10). `load_with_players` is gone; `load_with_viewers` replaces it.

### (c) Two flip views in one forward pass

The embedder's flip test-time augmentation used to run DINOv2 twice. It now runs both views as one batch of two. The vector is the same (cosine 1.0 against the two-pass vector on berry), so nothing in the gallery needs re-embedding and the eval harness does not need a re-run.

On the phone-box path the side-by-side embed starts as soon as the box passes the geometry gate, while breed checks it for dog mass. If breed turns the box down, that vector is thrown away and the server crop is embedded again.

### Measurements (2026-11-21, berry, image `snoutbook-ai:current`, stage bench, no network)

Breed + embed, median of interleaved rounds, ms. Measured at load 40 to 70 with swap full, so these are contended numbers:

| Variant | Total |
|---|---|
| ADR-0032 settings: 2 threads, two flip passes, one stage at a time | 2508 |
| 4 threads, one batch, one stage at a time | 2370 |
| 4 threads, one batch, side by side | 2281 |
| 2 threads, one batch, side by side | 2289 |

Every variant gave the same vector (minimum cosine 1.0).

## Consequences

- A scan can push Minecraft's tick time up while it runs (about 2 s of all four cores). That is Vortex's call.
- Memory protection is unchanged: the container is still capped at 1100 MB with no swap, and it is the first thing the kernel kills.
- int8 and ONNX were not done: both change the vectors, which means re-embedding the gallery and re-running the eval harness for a gain the measurements do not show is needed.
- Modal and Cloud Run are unchanged: `SCAN_THREADS` defaults to 0, which leaves torch alone and never reads the file.

## Alternatives considered

- **Keep yielding to Minecraft.** Overruled by Vortex.
- **A host helper that lowers `cpu_shares` while someone streams.** Exact, but it is a privileged helper for a case the thread drop already covers.
- **int8 quantization or ONNX Runtime.** They alter embeddings (see Consequences).
