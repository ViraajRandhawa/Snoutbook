"""deploy/migrate/readonly_rules.py: the cutover's read-only Firestore rules."""

from __future__ import annotations

import importlib.util
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "readonly_rules", ROOT / "deploy/migrate/readonly_rules.py"
)
assert spec and spec.loader
rr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rr)

SAMPLE = """
match /dogs/{d} {
  allow read: if true;
  // allow create: if anyone; (a comment, left alone)
  allow create: if signedIn()
                && f(request.resource.data, ';')   // a ';' in a string and a comment;
                && g([1, 2]);
  allow read, write: if isOwner(d);
  allow update, delete: if isOwner(d);
}
"""


def test_reads_stay_and_writes_go() -> None:
    out = rr.readonly(SAMPLE)
    assert "allow read: if true;" in out
    assert "// allow create: if anyone;" in out
    assert "allow create: if false;" in out and "g([1, 2])" not in out
    assert "allow read: if isOwner(d);" in out
    assert "allow delete, update: if false;" in out
    rr.check(out)


def test_check_catches_a_write() -> None:
    with pytest.raises(AssertionError):
        rr.check(SAMPLE)


def test_the_real_rules_convert() -> None:
    src = (ROOT / "firestore.rules").read_text()
    out = rr.readonly(src)
    rr.check(out)
    assert out.count("allow ") == src.count("allow ")
