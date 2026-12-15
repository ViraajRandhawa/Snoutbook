# ADR-0054: berry sheds scans on its own CPU wait, not the load average

> **Purpose:** Records the signal berry's AI service uses to turn scans away when the Pi is busy.
> **Class:** Permanent · **Status:** Proposed · **Amends:** [ADR-0032](ADR-0032-ai-service-on-berry.md) (the `load` rule, `SHED_LOAD` 6.0), [ADR-0034](ADR-0034-scans-first-on-berry.md) (which kept it)
> **Up:** [ADR Index](README.md) · **Related:** `ai-service/app/load_guard.py` · `deploy/berry/compose.yaml`

## Context

ADR-0032 refuses a scan with `503 SERVER_BUSY` when the host's 1-minute load is above `SHED_LOAD` (6.0), and the app then moves to Modal. Since 2026-12-11, berry runs its heavy work (tests, audits, builds, media jobs) under `heavy-run`: niced and ionice-idle. The AI container has the highest CPU weight on the box, so that work no longer slows a scan. It still lifts the load average, which counts every runnable task and every task in uninterruptible I/O, niced or not. On 2026-12-15 from 08:59 the service shed every scan at load 9-11.

Measured on berry that morning (General's w1 alert; sb38):

- **Load 5-7, while `/proc/stat` showed the CPU 72 % idle** and 0 % niced at that moment. The load was short bursts and I/O waits, not CPU demand.
- **The container's own cgroup CPU pressure** (`/sys/fs/cgroup/cpu.pressure`, `some`: the share of time a thread of ours was ready and waiting for a CPU), measured over a 4 s torch matmul burn at the same load:

  | Threads | Cores used | Waited | Throughput |
  |---|---|---|---|
  | 1 | 0.96 | 1.8 % | 11.4 matmuls/s |
  | 2 | 1.78 | 5.9 % | 19.0 matmuls/s |
  | 4 | 1.40 | 49.9 % | 8.0 matmuls/s |

  When the cores were ours, the wait stayed in single digits. When they really were taken, the wait read 50 % and throughput halved. The load average read the same 5-7 in both cases.
- The host's own `/proc/pressure/cpu` read 15-22 % throughout. It counts the niced work waiting behind us too, so it has the load average's flaw.

## Decision

- **The CPU signal is the container's own CPU wait.** A heavy request is refused (`cpu`) when the AI cgroup's `cpu.pressure` `some avg10` is above `SHED_CPU_PSI`, default **40** %.
  - This is "scans are slow right now", measured where it matters.
  - An idle service reads 0, so the first scan after a quiet spell always runs, and its own wait decides the next ones.
  - Where the file doesn't exist (no cgroup v2), the rule is off.
- **The load rule stays only as a backstop:** `SHED_LOAD` goes from 6.0 to **16** (four runnable tasks a core) for a host that is truly swamped.
- **Unchanged:**
  - `queue_full`;
  - `load_with_viewers` (4.5 while someone streams on Jellyfin, ADR-0034, which protects the stream, not the scan);
  - `memory` (host PSI);
  - healthz answers the same 503 as the scan routes.

## Consequences

- Niced `heavy-run` work no longer pushes scans to Modal, which spends Modal credit and is slower for the user.
- A scan that lands on a truly contended box runs slower once; the next one is refused. Before, every scan was refused for as long as the load stayed high.
- `healthz.load` counts the new `cpu` reason. Tune `SHED_CPU_PSI` from those counts and from scan times, not from the load.
- Not covered: a host-wide I/O storm that slows model loading without CPU wait. The load backstop and the memory rule remain for that.

## Alternatives considered

- **The service's own queue wait or scan latency.** It is direct, but it mixes in photo size and pipeline variance, and it needs a per-route target. It also only learns after a slow scan, just as the PSI rule does. PSI comes from the kernel and is free to read.
- **Load minus niced runnable tasks.** It still counts tasks in uninterruptible I/O, which made most of the measured load. It also needs a `/proc` scan each request.
- **Host CPU PSI.** It counts the niced work's own waiting (15-22 % measured) and so repeats the problem.
