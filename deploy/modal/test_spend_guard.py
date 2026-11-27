"""spend_guard's decision (ADR-0024, BUG-043): stop at $20 metered or any billed cost,
and fail closed when the billing summary can't be read. No Modal account needed."""

from __future__ import annotations

from types import SimpleNamespace

import pytest
from spend_guard import over_the_line, read_costs, run_guard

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
    stopped = run_guard(read, stop, STOP_AT, log=lines.append)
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
    assert "failing closed" in lines[0] and "PermissionError" in lines[0]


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
