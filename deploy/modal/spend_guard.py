"""The decision inside `spend_guard` (ADR-0024), kept free of Modal so it can be tested.

Modal ships this file into the guard image as /root/spend_guard.py. The Modal calls
themselves (read this month's billing summary, stop the app) are passed in, so the
tests need no Modal account and no network.

The owner's rule is that the card is never charged and the service may stop instead.
So the guard fails closed: a summary it can't read counts as over the line, and any
billed (out-of-pocket) cost stops the app whatever the metered number says.
"""

from __future__ import annotations

import math
from collections.abc import Callable
from typing import Any

Log = Callable[[str], None]


def read_costs(summary: Any) -> tuple[float, float]:
    """(metered, billed) from a billing summary, or (inf, inf) if it can't be read.

    Accepts the SDK's WorkspaceBillingSummary (attributes) or the CLI's JSON (a dict).
    """
    try:
        if isinstance(summary, dict):
            metered, billed = summary["metered_cost"], summary["billed_cost"]
        else:
            metered, billed = summary.metered_cost, summary.billed_cost
        metered_f, billed_f = float(metered), float(billed)
    except (AttributeError, KeyError, TypeError, ValueError):
        return float("inf"), float("inf")
    # NaN compares False with everything, which would read as "under the line".
    if math.isnan(metered_f) or math.isnan(billed_f):
        return float("inf"), float("inf")
    return metered_f, billed_f


def over_the_line(metered: float, billed: float, stop_at: float) -> bool:
    return metered >= stop_at or billed > 0


def run_guard(
    read_summary: Callable[[], Any],
    stop_app: Callable[[], None],
    stop_at: float,
    log: Log = print,
) -> bool:
    """Read the month's costs and stop the app if they are over the line.

    Returns True when it stopped the app. A failure to *read* is logged and treated as
    over the line (fail closed). A failure to *stop* is raised, so the scheduled run
    fails and Modal emails the owner: the app is then running with no working guard.
    """
    try:
        summary = read_summary()
    except Exception as e:  # noqa: BLE001 (any failure to read must fail closed)
        log(f"could not read the billing summary ({type(e).__name__}: {e}); failing closed")
        summary = None
    metered, billed = read_costs(summary)
    log(f"metered ${metered:.2f}, billed ${billed:.2f} (stop at ${stop_at:.2f})")
    if not over_the_line(metered, billed, stop_at):
        return False
    log("over the line: stopping the app")
    stop_app()
    log("stopped")
    return True
