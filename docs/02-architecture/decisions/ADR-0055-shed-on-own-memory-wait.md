# ADR-0055: berry sheds scans on its own memory wait, not the host's

> **Purpose:** Records the memory signal berry's AI service uses to turn scans away.
> **Class:** Permanent · **Status:** Proposed · **Amends:** [ADR-0032](ADR-0032-ai-service-on-berry.md) (the `memory` rule), [ADR-0054](ADR-0054-shed-on-own-cpu-wait.md) (which kept it)
> **Up:** [ADR Index](README.md) · **Related:** `ai-service/app/load_guard.py`

## Context

The service answered `503 SERVER_BUSY` when the **host's** memory pressure (`/proc/pressure/memory`, `some avg10`) was above 10 %. That number counts every process on berry that waits for memory, including other containers swapping in.

berry's health poller logs the reason with each change to "shed". Of the 27 logged with a reason up to 2026-12-24, 19 were `memory`, 7 `load`, 1 `load_with_viewers` and none `cpu`. Each was over by a poll or two (about a minute). The load was as low as 2.2.

The AI container's own `memory.pressure` had a total of 1.8 s of waiting in the 38 hours since its start on 2026-12-23, during which most of those sheds happened. In a sample where the host read 2.17 %, the container read 0.00.

## Decision

- **`memory`** is now the container's own `memory.pressure` `some avg10` above `SHED_MEM_PSI`, still 10 %. Where the file doesn't exist, the rule is off.
- **`memory_host`** is new: the host's reading above `SHED_HOST_MEM_PSI`, 40 %, as a backstop for a machine that is truly out of memory. 40 is a judgement, not a measurement.
- The 40 % CPU limit of ADR-0054 stays. It never fired.

## Consequences

- Fewer scans go to Modal while the Pi could have answered them.
- An idle service reads 0, so the first scan after a quiet spell runs even if part of the service was swapped out. It is slower once; the next is judged on its own wait.
- The poller's logged reasons show whether 40 is right.
