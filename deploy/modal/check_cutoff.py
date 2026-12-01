"""Refuse a deploy while the ADR-0040 cutoff is unset.

Run before every deploy (modal-deploy.yml, `modal deploy` itself, berry's
install.sh):  python deploy/modal/check_cutoff.py

The cutoff must be set (not the placeholder), be the same in both files, not be in
the future, and not be before the ruling it carries out: too early a date would drop
photos already learned from search.
"""

from __future__ import annotations

import datetime as dt
import pathlib
import re
import sys

PLACEHOLDER = dt.datetime(2027, 1, 1, tzinfo=dt.timezone.utc)
RULED = dt.datetime(2026, 12, 1, tzinfo=dt.timezone.utc)  # Vortex, 2026-12-01 (ADR-0040)

ROOT = pathlib.Path(__file__).resolve().parents[2]
FILES = (
    ROOT / "ai-service/app/pipeline/confirmations.py",
    ROOT / "deploy/modal/expire_confirmations.py",
)
LINE = re.compile(
    r"^PLAIN_ANSWERS_CUTOFF = dt\.datetime\(([\d, ]+), tzinfo=dt\.(?:UTC|timezone\.utc)\)$", re.M
)


def problem(sources: list[str], now: dt.datetime) -> str | None:
    """Why these sources must not be deployed, or None."""
    found = [LINE.findall(s) for s in sources]
    if any(len(f) != 1 for f in found):
        return "PLAIN_ANSWERS_CUTOFF is not one plain UTC date in each file"
    cutoffs = {
        dt.datetime(*(int(p) for p in f[0].split(",")), tzinfo=dt.timezone.utc) for f in found
    }
    if len(cutoffs) != 1:
        return "PLAIN_ANSWERS_CUTOFF differs between the two files"
    cutoff = cutoffs.pop()
    if cutoff == PLACEHOLDER:
        return "PLAIN_ANSWERS_CUTOFF is still the placeholder; set it (DEPLOY.md)"
    if cutoff > now:
        return f"PLAIN_ANSWERS_CUTOFF {cutoff.isoformat()} is in the future"
    if cutoff < RULED:
        return f"PLAIN_ANSWERS_CUTOFF {cutoff.isoformat()} is before the ruling of 2026-12-01"
    return None


if __name__ == "__main__":
    why = problem([f.read_text() for f in FILES], dt.datetime.now(dt.timezone.utc))
    if why is not None:
        print(f"NOT DEPLOYED: {why}", file=sys.stderr)
        sys.exit(1)
