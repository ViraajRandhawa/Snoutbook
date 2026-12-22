"""One account per email (ADR-0050): find accounts that share an address, and
merge one into another.

Supabase Auth links sign-ins that share a verified email, so there should be
none. This is for the rows that slip past it (legacy or hand-made ones), and
for a person who asks for two accounts to become one.

    python -m app.admin.supa.merge --dsn-file F                      # report
    python -m app.admin.supa.merge --dsn-file F --from A --into B    # dry run
    python -m app.admin.supa.merge --dsn-file F --from A --into B --yes

The rows move through ``claim_legacy_account`` (the one place that lists every
column holding a person). Where both accounts have one of something, ``into``
keeps its own, except the pack-board score, which is added up. Sign-ins and a
password ``into`` lacks move too; ``from`` is then deleted.
"""

from __future__ import annotations

import argparse
from typing import Any

from app.admin.supa.db import read_secret


class MergeError(RuntimeError):
    pass


def duplicates(cur: Any) -> list[tuple[str, list[str]]]:  # noqa: ANN401
    """``(email, ["id providers dogs=N", ...])`` for each address held twice."""
    cur.execute(
        """
        select lower(u.email),
               array_agg(u.id::text || ' ' ||
                 coalesce((select string_agg(i.provider, '+' order by i.provider)
                             from auth.identities i where i.user_id = u.id), 'no-sign-in')
                 || ' dogs=' || (select count(*) from public.dogs d where d.registered_by = u.id)
                 order by u.created_at, u.id)
          from auth.users u
         where coalesce(u.email, '') <> ''
         group by 1 having count(*) > 1 order by 1
        """
    )
    return [(email, list(accounts)) for email, accounts in cur.fetchall()]


def _user(cur: Any, uid: str) -> tuple[str, str | None]:  # noqa: ANN401
    cur.execute(
        "select lower(coalesce(email, '')), raw_app_meta_data ->> 'legacy_uid'"
        " from auth.users where id = %s for update",
        (uid,),
    )
    row = cur.fetchone()
    if row is None:
        raise MergeError(f"no user {uid}")
    return row[0], row[1]


# Weekly numbers count only for their own week; the later week is the live one.
_ADD_SCORES = """
update public.scores t set
  points = t.points + f.points, met = t.met + f.met, added = t.added + f.added,
  week_key = greatest(t.week_key, f.week_key),
  week_points = case
    when t.week_key is not distinct from f.week_key then t.week_points + f.week_points
    when coalesce(f.week_key, '') > coalesce(t.week_key, '') then f.week_points
    else t.week_points end,
  week_met = case
    when t.week_key is not distinct from f.week_key then t.week_met + f.week_met
    when coalesce(f.week_key, '') > coalesce(t.week_key, '') then f.week_met
    else t.week_met end,
  week_added = case
    when t.week_key is not distinct from f.week_key then t.week_added + f.week_added
    when coalesce(f.week_key, '') > coalesce(t.week_key, '') then f.week_added
    else t.week_added end,
  updated_at = now()
from public.scores f where t.uid = %(into)s and f.uid = %(from)s
"""


def merge(cur: Any, source: str, into: str, *, any_email: bool = False) -> int:  # noqa: ANN401
    """Moves ``source`` into ``into`` and deletes it; returns the rows moved.
    The caller's transaction decides whether it happens."""
    if source == into:
        raise MergeError("the two accounts are the same")
    source_email, source_legacy = _user(cur, source)
    into_email, into_legacy = _user(cur, into)
    if not any_email and (not source_email or source_email != into_email):
        raise MergeError("different email addresses (--any-email to merge anyway)")
    ids = {"from": source, "into": into}

    cur.execute(_ADD_SCORES, ids)
    for table, column in (
        ("scores", "uid"),
        ("profiles", "id"),
        ("consents", "user_id"),
        ("pending_meets", "uid"),
        ("confirm_quota", "uid"),
    ):
        cur.execute(
            f"delete from public.{table} where {column} = %(from)s and exists"  # noqa: S608
            f" (select 1 from public.{table} where {column} = %(into)s)",
            ids,
        )
    cur.execute(
        "delete from public.blocks where (user_id = %(from)s and blocked_id = %(into)s)"
        " or (user_id = %(into)s and blocked_id = %(from)s)",
        ids,
    )

    # Sign-ins. An email identity is keyed by its user's id, and one is enough.
    cur.execute(
        "delete from auth.identities where user_id = %(from)s and provider = 'email' and exists"
        " (select 1 from auth.identities where user_id = %(into)s and provider = 'email')",
        ids,
    )
    cur.execute(
        "update auth.identities set provider_id = %(into)s::text,"
        " identity_data = identity_data || jsonb_build_object('sub', %(into)s::text)"
        " where user_id = %(from)s and provider = 'email'",
        ids,
    )
    cur.execute("update auth.identities set user_id = %(into)s where user_id = %(from)s", ids)
    # A password on an address nobody confirmed may be a stranger's: it neither stays
    # nor comes along.
    cur.execute(
        "update auth.users set encrypted_password = ''"
        " where id = %(into)s and email_confirmed_at is null"
        " and coalesce(encrypted_password, '') <> ''",
        ids,
    )
    cur.execute(
        "update auth.users t set encrypted_password = f.encrypted_password from auth.users f"
        " where t.id = %(into)s and f.id = %(from)s and coalesce(t.encrypted_password, '') = ''"
        " and f.email_confirmed_at is not null"
        " and coalesce(f.encrypted_password, '') <> ''",
        ids,
    )

    # claim_legacy_account moves an anonymous placeholder found by legacy_uid.
    tag = f"merge:{source}"
    cur.execute(
        "update auth.users set is_anonymous = true, raw_app_meta_data ="
        " coalesce(raw_app_meta_data, '{}'::jsonb) || jsonb_build_object('legacy_uid', %s::text)"
        " where id = %s",
        (tag, source),
    )
    cur.execute("select public.claim_legacy_account(%s, %s)", (tag, into))
    moved = int(cur.fetchone()[0])

    # Put back the real legacy uid, and list the sign-ins the account now has.
    cur.execute(
        "update auth.users set raw_app_meta_data = (raw_app_meta_data - 'legacy_uid')"
        " || jsonb_strip_nulls(jsonb_build_object('legacy_uid', %(legacy)s::text))"
        " || jsonb_build_object('providers', (select coalesce(jsonb_agg(distinct provider), '[]')"
        "      from auth.identities where user_id = %(into)s))"
        " where id = %(into)s",
        {"into": into, "legacy": into_legacy or source_legacy},
    )
    return moved


class _DryRun(Exception):
    pass


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="python -m app.admin.supa.merge")
    ap.add_argument("--dsn-file", required=True)
    ap.add_argument("--from", dest="source", help="the account that goes away")
    ap.add_argument("--into", help="the account that stays")
    ap.add_argument("--any-email", action="store_true")
    ap.add_argument("--yes", action="store_true", help="do it; without, nothing changes")
    args = ap.parse_args(argv)
    if bool(args.source) != bool(args.into):
        ap.error("--from and --into go together")

    import psycopg

    with psycopg.connect(read_secret(args.dsn_file, "--dsn-file")) as conn:
        if not args.source:
            with conn.cursor() as cur:
                found = duplicates(cur)
            for email, accounts in found:
                print(email)
                for account in accounts:
                    print(f"  {account}")
            print(f"{len(found)} address(es) with more than one account")
            return 0
        try:
            with conn.transaction(), conn.cursor() as cur:
                moved = merge(cur, args.source, args.into, any_email=args.any_email)
                if not args.yes:
                    raise _DryRun
        except _DryRun:
            print(f"dry run: {moved} row(s) would move. Add --yes to do it.")
            return 0
        except MergeError as e:
            print(e)
            return 1
    print(f"merged: {moved} row(s) moved, {args.source} deleted")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
