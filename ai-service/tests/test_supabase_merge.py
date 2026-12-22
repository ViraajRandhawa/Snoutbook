"""app.admin.supa.merge against a real Postgres with the schema applied. Run by
the "Supabase schema" workflow; skipped unless SB_TEST_DSN names a database."""

from __future__ import annotations

import os
import uuid
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import pytest

from app.admin.supa import merge

DSN = os.environ.get("SB_TEST_DSN", "")
pytestmark = pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")


@pytest.fixture
def cur() -> Iterator[Any]:
    """Everything in one transaction, rolled back."""
    import psycopg

    conn = psycopg.connect(DSN)
    try:
        with conn.cursor() as c:
            yield c
    finally:
        conn.rollback()
        conn.close()


def _one(cur: Any, sql: str, *params: Any) -> Any:  # noqa: ANN401
    cur.execute(sql, params)
    row = cur.fetchone()
    return row[0] if row else None


def _user(cur: Any, email: str, provider: str, legacy: str | None = None) -> str:  # noqa: ANN401
    uid = str(uuid.uuid4())
    cur.execute(
        "insert into auth.users"
        " (id, email, raw_app_meta_data, encrypted_password, email_confirmed_at) values"
        " (%s, %s, jsonb_strip_nulls(jsonb_build_object('legacy_uid', %s::text)), %s, now())",
        (uid, email, legacy, "hash" if provider == "email" else ""),
    )
    cur.execute(
        "insert into auth.identities (provider_id, user_id, identity_data, provider, created_at,"
        " updated_at) values (%s, %s, jsonb_build_object('sub', %s::text, 'email', %s::text),"
        " %s, now(), now())",
        (uid if provider == "email" else f"g-{uid}", uid, uid, email, provider),
    )
    return uid


def _setup(cur: Any) -> tuple[str, str, str]:  # noqa: ANN401
    tag = "dup" + uuid.uuid4().hex[:8]  # letters, so tag.upper() really differs
    keep = _user(cur, f"{tag}@example.com", "google")
    gone = _user(cur, f"{tag.upper()}@example.com", "email", legacy=f"fb{tag}")
    cur.execute(
        "insert into profiles (id, display_name) values (%s, 'Kept'), (%s, 'Gone')", (keep, gone)
    )
    dog = f"d{tag}"
    cur.execute(
        "insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by)"
        " values (%s, 'Bruno', 'male', 'adult', 'no', 'street', %s)",
        (dog, gone),
    )
    cur.execute(
        "insert into comments (id, dog_id, body, author_id, author_name)"
        " values (%s, %s, 'good boy', %s, 'Gone')",
        (f"c{tag}", dog, gone),
    )
    cur.execute("insert into meets (uid, dog_id) values (%s, %s), (%s, %s)", (keep, dog, gone, dog))
    cur.execute(
        "insert into scores (uid, points, week_key, week_points) values"
        " (%s, 5, '2026-W49', 5), (%s, 7, '2026-W50', 2)",
        (keep, gone),
    )
    return keep, gone, f"{tag}@example.com"


def test_duplicates_are_found_whatever_the_case(cur: Any) -> None:  # noqa: ANN401
    keep, gone, email = _setup(cur)
    found = dict(merge.duplicates(cur))
    assert sorted(a.split()[0] for a in found[email]) == sorted([keep, gone])
    assert any(a.endswith("email dogs=1") for a in found[email])


def test_merge_leaves_the_password_of_an_unconfirmed_account(cur: Any) -> None:  # noqa: ANN401
    keep, gone, _ = _setup(cur)
    cur.execute("update auth.users set email_confirmed_at = null where id = %s", (gone,))
    merge.merge(cur, gone, keep)
    assert not _one(cur, "select encrypted_password from auth.users where id = %s", keep)


def test_merge_drops_an_unconfirmed_password_on_the_account_that_stays(cur: Any) -> None:  # noqa: ANN401
    keep, gone, _ = _setup(cur)
    cur.execute(
        "update auth.users set encrypted_password = 'stranger', email_confirmed_at = null"
        " where id = %s",
        (keep,),
    )
    merge.merge(cur, gone, keep)
    assert _one(cur, "select encrypted_password from auth.users where id = %s", keep) == "hash"


def test_merge_moves_everything_and_deletes_the_other(cur: Any) -> None:  # noqa: ANN401
    keep, gone, email = _setup(cur)
    assert merge.merge(cur, gone, keep) > 0

    assert _one(cur, "select count(*) from auth.users where id = %s", gone) == 0
    assert _one(cur, "select registered_by::text from dogs where registered_by = %s", keep) == keep
    assert _one(cur, "select count(*) from comments where author_id = %s", keep) == 1
    assert _one(cur, "select count(*) from meets where uid = %s", keep) == 1
    assert _one(cur, "select display_name from profiles where id = %s", keep) == "Kept"
    cur.execute("select points, week_key, week_points from scores where uid = %s", (keep,))
    assert cur.fetchone() == (12, "2026-W50", 2)
    cur.execute(
        "select provider, provider_id from auth.identities where user_id = %s order by provider",
        (keep,),
    )
    assert cur.fetchall() == [("email", keep), ("google", f"g-{keep}")]
    assert _one(cur, "select encrypted_password from auth.users where id = %s", keep) == "hash"
    cur.execute(
        "select raw_app_meta_data ->> 'legacy_uid', raw_app_meta_data -> 'providers'"
        " from auth.users where id = %s",
        (keep,),
    )
    legacy, providers = cur.fetchone()
    assert legacy.startswith("fb")
    assert sorted(providers) == ["email", "google"]
    assert email not in dict(merge.duplicates(cur))


def test_refuses_two_different_addresses(cur: Any) -> None:  # noqa: ANN401
    keep, _, _ = _setup(cur)
    other = _user(cur, f"{uuid.uuid4().hex}@privaterelay.appleid.com", "apple")
    with pytest.raises(merge.MergeError):
        merge.merge(cur, other, keep)
    with pytest.raises(merge.MergeError):
        merge.merge(cur, keep, keep)


def test_main_changes_nothing_without_yes(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    import psycopg

    with psycopg.connect(DSN) as conn, conn.cursor() as c:
        keep, gone, _ = _setup(c)
    dsn = tmp_path / "dsn"
    dsn.write_text(DSN)
    base = ["--dsn-file", str(dsn), "--from", gone, "--into", keep]
    try:
        assert merge.main(base) == 0
        assert "dry run" in capsys.readouterr().out
        with psycopg.connect(DSN) as conn, conn.cursor() as c:
            assert _one(c, "select count(*) from auth.users where id = %s", gone) == 1
        assert merge.main([*base, "--yes"]) == 0
        with psycopg.connect(DSN) as conn, conn.cursor() as c:
            assert _one(c, "select count(*) from auth.users where id = %s", gone) == 0
    finally:
        with psycopg.connect(DSN) as conn, conn.cursor() as c:
            c.execute("delete from dogs where registered_by in (%s, %s)", (keep, gone))
            c.execute("delete from auth.users where id in (%s, %s)", (keep, gone))
