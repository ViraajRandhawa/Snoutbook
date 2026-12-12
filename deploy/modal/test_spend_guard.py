"""spend_guard's decision (ADR-0024, BUG-043): stop at $20 metered or any billed cost,
and fail closed when the billing summary can't be read; and the deploy workflow's
pre-deploy check of the guard token. No Modal account needed."""

from __future__ import annotations

from types import SimpleNamespace

import pytest
from spend_guard import (
    READ_DELAYS_S,
    READ_TIMEOUT_S,
    check_before_deploy,
    over_the_line,
    read_costs,
    run_guard,
)

STOP_AT = 20.0


class Stopper:
    def __init__(self, fail: bool = False) -> None:
        self.calls = 0
        self.fail = fail

    def __call__(self) -> None:
        self.calls += 1
        if self.fail:
            raise RuntimeError("AppStop denied")


def _summary(metered: object, billed: object) -> SimpleNamespace:
    return SimpleNamespace(metered_cost=metered, billed_cost=billed)


def _run(read, stop: Stopper) -> tuple[bool, list[str]]:
    lines: list[str] = []
    slept: list[float] = []
    stopped = run_guard(read, stop, STOP_AT, log=lines.append, sleep=slept.append, timeout_s=0.2)
    assert slept == list(READ_DELAYS_S[: len(slept)])
    return stopped, lines


def test_under_the_line_leaves_the_app_running():
    stop = Stopper()
    stopped, lines = _run(lambda: _summary("4.37", "0"), stop)
    assert not stopped and stop.calls == 0
    assert lines == ["metered $4.37, billed $0.00 (stop at $20.00)"]


@pytest.mark.parametrize("metered", ["20", "20.00", "31.5"])
def test_metered_at_or_over_the_line_stops(metered):
    stop = Stopper()
    stopped, _ = _run(lambda: _summary(metered, "0"), stop)
    assert stopped and stop.calls == 1


def test_any_billed_cost_stops_even_under_the_metered_line():
    stop = Stopper()
    stopped, _ = _run(lambda: _summary("1.00", "0.01"), stop)
    assert stopped and stop.calls == 1


def test_a_failed_read_fails_closed():
    """BUG-043: the read raised on every run and the guard never reached its check."""

    def read():
        raise PermissionError("container client may not read workspace billing")

    stop = Stopper()
    stopped, lines = _run(read, stop)
    assert stopped and stop.calls == 1
    tries = len(READ_DELAYS_S) + 1
    assert len([x for x in lines if "PermissionError" in x]) == tries
    assert any("failing closed" in x for x in lines)


@pytest.mark.parametrize("bad", [None, "raise", "hang"])
def test_one_bad_read_does_not_stop_the_app(bad):
    """Stopping is permanent until a deploy, so one blip must not do it."""
    import threading

    calls = 0

    def read():
        nonlocal calls
        calls += 1
        if calls > 1:
            return _summary("4.37", "0")
        if bad == "raise":
            raise ConnectionError("reset")
        if bad == "hang":
            threading.Event().wait(5)
        return None

    stop = Stopper()
    stopped, lines = _run(read, stop)
    assert not stopped and stop.calls == 0 and calls == 2
    assert "try 1 of" in lines[0]


def test_a_read_that_recovers_over_the_line_still_stops():
    answers = iter([None, _summary("20.01", "0")])
    stop = Stopper()
    stopped, _ = _run(lambda: next(answers), stop)
    assert stopped and stop.calls == 1


def test_a_read_over_the_line_stops_at_once():
    calls = 0

    def read():
        nonlocal calls
        calls += 1
        return _summary("25", "0")

    stopped, _ = _run(read, Stopper())
    assert stopped and calls == 1


def test_retries_fit_inside_the_modal_timeout():
    import pathlib
    import re

    source = (pathlib.Path(__file__).parent / "snoutbook_ai.py").read_text()
    before = source[: source.index("def spend_guard")]
    timeout = int(re.findall(r"timeout=(\d+)", before)[-1])
    worst = sum(READ_DELAYS_S) + (len(READ_DELAYS_S) + 1) * READ_TIMEOUT_S
    assert worst + 120 <= timeout


@pytest.mark.parametrize(
    "summary",
    [
        None,
        {},
        {"metered_cost": "4.00"},
        {"metered_cost": "n/a", "billed_cost": "0"},
        _summary("NaN", "0"),
        _summary("1.00", None),
        object(),
    ],
)
def test_an_unreadable_summary_fails_closed(summary):
    stop = Stopper()
    stopped, _ = _run(lambda: summary, stop)
    assert stopped and stop.calls == 1


def test_the_cli_json_shape_is_read_too():
    assert read_costs({"metered_cost": "3.5", "billed_cost": "0"}) == (3.5, 0.0)


def test_decimal_values_from_the_sdk_are_read():
    from decimal import Decimal

    assert read_costs(_summary(Decimal("19.99"), Decimal(0))) == (19.99, 0.0)


def test_a_failed_stop_is_raised_so_modal_emails():
    stop = Stopper(fail=True)
    with pytest.raises(RuntimeError, match="AppStop denied"):
        _run(lambda: _summary("25", "0"), stop)
    assert stop.calls == 1


def test_over_the_line_boundaries():
    assert not over_the_line(19.99, 0.0, STOP_AT)
    assert over_the_line(20.0, 0.0, STOP_AT)
    assert over_the_line(0.0, 0.01, STOP_AT)
    assert over_the_line(float("inf"), float("inf"), STOP_AT)


def _check(read) -> list[str]:
    lines: list[str] = []
    check_before_deploy(read, STOP_AT, log=lines.append)
    return lines


def test_check_passes_under_the_line():
    assert _check(lambda: _summary("4.37", "0")) == [
        "guard token OK: metered $4.37, billed $0.00 (stop at $20.00)"
    ]


def test_check_fails_when_the_token_cant_read_billing():
    def read():
        raise PermissionError("not allowed")

    with pytest.raises(RuntimeError, match="can't read billing.*PermissionError"):
        _check(read)


@pytest.mark.parametrize("summary", [None, {}, _summary("NaN", "0"), object()])
def test_check_fails_on_an_unreadable_summary(summary):
    with pytest.raises(RuntimeError, match="no readable"):
        _check(lambda: summary)


@pytest.mark.parametrize(("metered", "billed"), [("20", "0"), ("3", "0.01")])
def test_check_fails_when_already_over_the_line(metered, billed):
    with pytest.raises(RuntimeError, match="already over the line"):
        _check(lambda: _summary(metered, billed))


def test_the_check_and_the_guard_share_one_stop_line():
    import ast
    import pathlib

    def stop_at(name: str) -> float:
        tree = ast.parse((pathlib.Path(__file__).parent / name).read_text())
        for node in tree.body:
            if isinstance(node, ast.AnnAssign | ast.Assign):
                targets = [node.target] if isinstance(node, ast.AnnAssign) else node.targets
                if any(getattr(t, "id", None) == "STOP_AT_USD" for t in targets):
                    return ast.literal_eval(node.value)
        raise AssertionError(f"no STOP_AT_USD in {name}")

    assert stop_at("guard_check.py") == stop_at("snoutbook_ai.py")


# --- the stop email ------------------------------------------------------------


def _run_notified(read, stop: Stopper, notify) -> tuple[bool, list[str]]:
    lines: list[str] = []
    stopped = run_guard(
        read, stop, STOP_AT, log=lines.append, sleep=lambda s: None, timeout_s=0.2, notify=notify
    )
    return stopped, lines


def test_a_stop_emails_first_then_stops():
    order: list[str] = []
    stop = Stopper()
    stopped, _ = _run_notified(
        lambda: _summary("27.4", "0"),
        stop,
        lambda subject, text: order.append(f"mail:{subject}:{text}"),
    )
    assert stopped and stop.calls == 1
    ((mail,),) = [order]
    assert "spend guard stopped" in mail and "$27.40 metered" in mail and "reports@" in mail


def test_a_failed_email_never_holds_the_stop_back():
    def broken(subject: str, text: str) -> None:
        raise RuntimeError("Resend 500")

    stop = Stopper()
    stopped, lines = _run_notified(lambda: _summary("30", "0"), stop, broken)
    assert stopped and stop.calls == 1
    assert any("could not send the stop email (RuntimeError)" in line for line in lines)


def test_no_email_under_the_line():
    mails: list[str] = []
    stop = Stopper()
    stopped, _ = _run_notified(lambda: _summary("5", "0"), stop, lambda s, t: mails.append(s))
    assert not stopped and mails == [] and stop.calls == 0
