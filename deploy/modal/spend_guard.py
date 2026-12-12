"""The decision inside `spend_guard` (ADR-0024), kept free of Modal so it can be tested.

Modal ships this file into the guard image as /root/spend_guard.py. The Modal calls
themselves (read this month's billing summary, stop the app) are passed in, so the
tests need no Modal account and no network.

The owner's rule is that the card is never charged and the service may stop instead.
So the guard fails closed: a summary it can't read counts as over the line, and any
billed (out-of-pocket) cost stops the app whatever the metered number says.

Stopping is permanent until someone deploys again, and it takes the fallback scans and
every nightly job with it. So one failed read isn't enough: the read is tried again
within the same run (READ_DELAYS_S, each try cut off after READ_TIMEOUT_S). Tolerated is
a billing API that is down for up to about eight minutes; after that the run stops the
app. Nothing is carried over between runs, so two bad hours can't add up to a pass.
What that costs at most: `serve` is one container of 2 cores and 3 GiB, about $0.12 an
hour at full use, so ten unread minutes are about two cents.
"""

from __future__ import annotations

import math
import threading
import time
from collections.abc import Callable
from typing import Any

Log = Callable[[str], None]

# Waits between tries. With READ_TIMEOUT_S per try the worst case is 630 s, which must
# stay under spend_guard's Modal timeout: a killed run stops nothing.
READ_DELAYS_S = (15.0, 45.0, 120.0, 300.0)
READ_TIMEOUT_S = 30.0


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


def _read_once(read_summary: Callable[[], Any], timeout_s: float) -> Any:
    """``read_summary()``, or TimeoutError: a read that hangs must not use up the run."""
    out: list[Any] = []
    err: list[BaseException] = []

    def work() -> None:
        try:
            out.append(read_summary())
        except BaseException as e:  # noqa: BLE001 (re-raised in the caller's thread)
            err.append(e)

    thread = threading.Thread(target=work, daemon=True)
    thread.start()
    thread.join(timeout_s)
    if err:
        raise err[0]
    if not out:
        raise TimeoutError(f"no answer in {timeout_s:g} s")
    return out[0]


def read_with_retries(
    read_summary: Callable[[], Any],
    log: Log = print,
    *,
    sleep: Callable[[float], None] = time.sleep,
    timeout_s: float = READ_TIMEOUT_S,
) -> tuple[float, float]:
    """The month's (metered, billed); (inf, inf) when no try could read them."""
    tries = len(READ_DELAYS_S) + 1
    for attempt in range(1, tries + 1):
        try:
            costs = read_costs(_read_once(read_summary, timeout_s))
            why = "no readable metered_cost / billed_cost"
        except Exception as e:  # noqa: BLE001 (any failure to read is a failed try)
            costs = (math.inf, math.inf)
            why = f"{type(e).__name__}: {e}"
        # An infinite cost is how read_costs says "unreadable".
        if not any(math.isinf(c) for c in costs):
            return costs
        log(f"could not read the billing summary, try {attempt} of {tries} ({why})")
        if attempt < tries:
            sleep(READ_DELAYS_S[attempt - 1])
    return math.inf, math.inf


def run_guard(
    read_summary: Callable[[], Any],
    stop_app: Callable[[], None],
    stop_at: float,
    log: Log = print,
    *,
    sleep: Callable[[float], None] = time.sleep,
    timeout_s: float = READ_TIMEOUT_S,
    notify: Callable[[str, str], None] | None = None,
) -> bool:
    """Read the month's costs and stop the app if they are over the line.

    Returns True when it stopped the app. A failure to *read* is retried within the run
    (see the module's docstring), then treated as over the line (fail closed). A failure to *stop* is raised, so the scheduled run
    fails and Modal emails the owner: the app is then running with no working guard.
    """
    metered, billed = read_with_retries(read_summary, log, sleep=sleep, timeout_s=timeout_s)
    if math.isinf(metered):
        log("no try could read it; failing closed")
    log(f"metered ${metered:.2f}, billed ${billed:.2f} (stop at ${stop_at:.2f})")
    if not over_the_line(metered, billed, stop_at):
        return False
    log("over the line: stopping the app")
    if notify is not None:
        # Before the stop: the guard runs inside the app it stops, so nothing after
        # stop_app() is sure to run. A failed email never holds the stop back.
        try:
            notify(
                "Snoutbook: Modal spend guard stopped the AI app",
                f"This month's Modal cost reached ${metered:.2f} metered, ${billed:.2f} billed "
                f"(stop line ${stop_at:.2f}), or the bill could not be read.\n\n"
                "Stopped with it: the Modal AI fallback, report emails to reports@ (the "
                "24-hour report duty), the daily deletion purge and the board recount.\n"
                "Scans still work while berry's AI is up. Redeploy deploy/modal/snoutbook_ai.py "
                "once the month rolls over or the credit is topped up.",
            )
        except Exception as e:  # noqa: BLE001
            log(f"could not send the stop email ({type(e).__name__})")
    stop_app()
    log("stopped")
    return True


def check_before_deploy(read_summary: Callable[[], Any], stop_at: float, log: Log = print) -> None:
    """Raise unless the guard could do its job right now (the deploy workflow's gate).

    Same read as `run_guard`, but it never stops anything. It fails when the summary
    can't be read (the guard would stop the app within the hour) and when the month is
    already over the line (the guard would stop a fresh deploy at its next run).
    """
    try:
        summary = read_summary()
    except Exception as e:  # noqa: BLE001 (any failure to read is a failed check)
        raise RuntimeError(
            f"the guard token can't read billing ({type(e).__name__}: {e}); "
            "replace the snoutbook-guard secret before deploying"
        ) from None
    metered, billed = read_costs(summary)
    if math.isinf(metered):
        raise RuntimeError("the billing summary has no readable metered_cost / billed_cost")
    log(f"guard token OK: metered ${metered:.2f}, billed ${billed:.2f} (stop at ${stop_at:.2f})")
    if over_the_line(metered, billed, stop_at):
        raise RuntimeError("already over the line this month: the guard would stop a deploy within the hour")
