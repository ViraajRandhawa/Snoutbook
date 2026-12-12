"""Read-only Firestore rules for the Supabase cutover (ADR-0049, runbook step 4).

Rewrites every ``allow`` in firestore.rules so reads stay exactly as they are and no
write can pass: a write-only statement becomes ``if false``, a mixed one keeps only
its read part. Old builds keep showing data until they update; their writes fail with
the usual "couldn't save". Usage::

    python3 deploy/migrate/readonly_rules.py firestore.rules > firestore.readonly.rules
"""

from __future__ import annotations

import re
import sys

READ = {"read", "get", "list"}
WRITE = {"write", "create", "update", "delete"}
ALLOW = re.compile(r"\ballow\s+([a-z,\s]+?)\s*:")


def _end(text: str, start: int) -> int:
    """Index just past the ``;`` that ends the statement at ``start`` (depth 0)."""
    depth = 0
    quote = ""
    i = start
    while i < len(text):
        ch = text[i]
        if quote:
            if ch == "\\":
                i += 1
            elif ch == quote:
                quote = ""
        elif text.startswith("//", i):
            i = text.find("\n", i)
            if i < 0:
                break
        elif ch in "'\"":
            quote = ch
        elif ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == ";" and depth == 0:
            return i + 1
        i += 1
    raise ValueError(f"unterminated allow at {start}")


def readonly(rules: str) -> str:
    out = []
    pos = 0
    for m in ALLOW.finditer(rules):
        if m.start() < pos or "//" in rules[rules.rfind("\n", 0, m.start()) + 1 : m.start()]:
            continue
        end = _end(rules, m.end())
        ops = {o.strip() for o in m.group(1).split(",") if o.strip()}
        unknown = ops - READ - WRITE
        if unknown:
            raise ValueError(f"unknown operation {unknown}")
        out.append(rules[pos : m.start()])
        reads = sorted(ops & READ)
        if not ops & WRITE:
            out.append(rules[m.start() : end])
        elif reads:
            out.append(f"allow {', '.join(reads)}:{rules[m.end() : end]}")
        else:
            out.append(f"allow {', '.join(sorted(ops))}: if false;")
        pos = end
    out.append(rules[pos:])
    return "".join(out)


def check(rules: str) -> None:
    """Every write-capable statement left must be ``if false``."""
    for m in ALLOW.finditer(rules):
        if "//" in rules[rules.rfind("\n", 0, m.start()) + 1 : m.start()]:
            continue
        ops = {o.strip() for o in m.group(1).split(",")}
        body = rules[m.end() : _end(rules, m.end())].strip()
        if ops & WRITE and body != "if false;":
            raise AssertionError(f"write still allowed: {rules[m.start() : m.end() + 60]!r}")


if __name__ == "__main__":
    src = open(sys.argv[1]).read()  # noqa: SIM115, PTH123
    result = readonly(src)
    check(result)
    sys.stdout.write(result)
