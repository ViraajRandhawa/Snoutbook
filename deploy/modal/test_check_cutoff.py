"""No deploy while the ADR-0040 cutoff is unset (check_cutoff.py)."""

import datetime as dt
import pathlib

import check_cutoff
import pytest

UTC = dt.timezone.utc
NOW = dt.datetime(2026, 12, 10, 12, 0, tzinfo=UTC)


def source(when: str, utc: str = "dt.UTC") -> str:
    return f"x = 1\nPLAIN_ANSWERS_CUTOFF = dt.datetime({when}, tzinfo={utc})\n"


def both(when: str) -> list[str]:
    return [source(when), source(when, "dt.timezone.utc")]


def test_a_set_cutoff_passes_and_still_passes_months_later():
    assert check_cutoff.problem(both("2026, 12, 10, 11, 30"), NOW) is None
    assert check_cutoff.problem(both("2026, 12, 10, 11, 30"), NOW + dt.timedelta(days=200)) is None


def test_the_placeholder_is_refused_even_once_it_is_past():
    for now in (NOW, dt.datetime(2027, 6, 1, tzinfo=UTC)):
        assert "placeholder" in check_cutoff.problem(both("2027, 1, 1"), now)


@pytest.mark.parametrize(
    ("sources", "why"),
    [
        (both("2026, 12, 10, 12, 1"), "future"),
        (both("2026, 11, 30"), "before the ruling"),
        ([source("2026, 12, 10"), source("2026, 12, 9")], "differs"),
        ([source("2026, 12, 10"), "nothing here"], "not one plain"),
    ],
)
def test_a_wrong_cutoff_is_refused(sources, why):
    assert why in check_cutoff.problem(sources, NOW)


def test_it_reads_the_real_files():
    found = [check_cutoff.LINE.findall(f.read_text()) for f in check_cutoff.FILES]
    assert all(len(f) == 1 for f in found)


def test_every_way_to_deploy_runs_it():
    root = pathlib.Path(check_cutoff.__file__).resolve().parents[2]
    for path in (
        ".github/workflows/modal-deploy.yml",
        "deploy/berry/install.sh",
        "deploy/modal/snoutbook_ai.py",
        "deploy/modal/snoutbook_upkeep.py",
    ):
        assert "check_cutoff.py" in (root / path).read_text(), path
