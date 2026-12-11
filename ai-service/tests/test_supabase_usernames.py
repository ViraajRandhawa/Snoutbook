"""Usernames (sb39): two people claiming one name at the same moment, on two real
connections. One gets it, the other gets "taken", never an error. Skipped without
SB_TEST_DSN; the rest of the username rules are pgTAP (supabase/tests/17_usernames.sql).
"""

from __future__ import annotations

import json
import os
import threading
import uuid
from collections.abc import Iterator
from typing import Any

import pytest

DSN = os.environ.get("SB_TEST_DSN", "")
pytestmark = pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")


def connect() -> Any:  # noqa: ANN401 — psycopg.Connection
    import psycopg

    return psycopg.connect(DSN)


@pytest.fixture
def people() -> Iterator[tuple[str, str]]:
    a, b = str(uuid.uuid4()), str(uuid.uuid4())
    with connect() as c:
        c.execute("insert into auth.users (id) values (%s), (%s)", (a, b))
        c.execute("insert into profiles (id, display_name) values (%s, 'A'), (%s, 'B')", (a, b))
    yield a, b
    with connect() as c:
        c.execute("delete from auth.users where id in (%s, %s)", (a, b))


def as_user(conn: Any, uid: str) -> None:  # noqa: ANN401
    claims = json.dumps({"sub": uid, "role": "authenticated"})
    conn.execute("set local role authenticated")
    conn.execute("select set_config('request.jwt.claims', %s, true)", (claims,))


def claim(conn: Any, name: str) -> str:  # noqa: ANN401
    return conn.execute("select set_username(%s)", (name,)).fetchone()[0]


@pytest.mark.parametrize("first_commits", [True, False])
def test_a_race_for_one_name(people: tuple[str, str], first_commits: bool) -> None:
    a, b = people
    name = f"race{uuid.uuid4().hex[:8]}"
    ca, cb = connect(), connect()
    try:
        as_user(ca, a)
        assert claim(ca, name) == "ok"  # a holds it, not yet committed
        as_user(cb, b)
        result: dict[str, object] = {}

        def second() -> None:
            try:
                result["b"] = claim(cb, name)
                cb.commit()
            except Exception as e:  # noqa: BLE001 — the test asserts there is none
                result["b"] = e

        t = threading.Thread(target=second)
        t.start()
        t.join(1.0)
        assert t.is_alive(), "b should wait on a's uncommitted claim"
        if first_commits:
            ca.commit()
        else:
            ca.rollback()
        t.join(10)
        assert not t.is_alive()
        assert result["b"] == ("taken" if first_commits else "ok")
    finally:
        ca.close()
        cb.close()
    with connect() as c:
        owner = c.execute("select id::text from profiles where username = %s", (name,)).fetchone()
    assert owner == ((a,) if first_commits else (b,))
