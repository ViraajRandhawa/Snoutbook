"""The pack board on Postgres: each call is one ``board_*`` function
(``supabase/migrations/..._service.sql``), which does in one transaction what
``app/admin/scoreboard.py`` does in a Firestore one."""

from __future__ import annotations

from typing import Any

from app.admin.scoreboard import DogScan, Meet, Offer, Undo
from app.admin.supa.db import Db


class SupabaseBoard:
    def __init__(self, db: Db) -> None:
        self._db = db

    def _call(self, fn: str, *args: Any) -> Any:  # noqa: ANN401 — the function's result
        marks = ", ".join(["%s"] * len(args))
        return self._db.one(f"select public.{fn}({marks})", args)

    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None:
        r = self._call("board_record_meet", uid, dog_id, owner_uid, scan_id)
        return Meet(r["dog_id"], int(r["points"]), bool(r["first"])) if r else None

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None:
        self._call("board_offer", uid, list(dog_ids), scan_id)

    def find_offer(self, uid: str, dog_id: str, scan_id: str | None = None) -> Offer | None:
        # p_scan only when named: the 2-argument form works before and after
        # migration 20261211101400_meet_offers (its default is null).
        r = self._call("board_find_offer", uid, dog_id, *_named(scan_id))
        return Offer(r.get("scan_id")) if r is not None else None

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
        return bool(self._call("board_picked", uid, dog_id, scan_id, below))

    def area_picked(self, uid: str, dog_id: str, scan_id: str) -> bool:
        return bool(self._call("board_area_picked", uid, dog_id, scan_id))

    def record_dog_scan(self, uid: str, dog_id: str, scan_id: str | None = None) -> DogScan | None:
        r = self._call("board_record_dog_scan", uid, dog_id, scan_id)
        return DogScan(int(r["week_pickers"]), bool(r["first_this_week"])) if r else None

    def undo_pick(self, uid: str, scan_id: str) -> Undo | None:
        r = self._call("board_undo_pick", uid, scan_id)
        return Undo(r["dog_id"], int(r["points"])) if r else None

    def close_offer(self, uid: str, scan_id: str | None = None) -> None:
        self._call("board_close_offer", uid, *_named(scan_id))

    def record_add(self, uid: str, dog_id: str) -> int | None:
        r = self._call("board_record_add", uid, dog_id)
        return int(r) if r is not None else None

    def scans_today(self, uid: str) -> int:
        """The receipts this account's scans left in the last 24 hours, berry's and
        Modal's together. They are kept that long anyway, so nothing more is stored.
        Raises after 1.5 s: nobody waits longer, and the connection is needed."""

        def work(cur: Any) -> int:  # noqa: ANN401
            cur.execute("select set_config('statement_timeout', '1500ms', true)")
            cur.execute(
                "select count(*) from scan_receipts"
                " where uid = %s::uuid and created_at > now() - interval '24 hours'",
                (uid,),
            )
            return int(cur.fetchone()[0])

        return self._db.run(work)

    def refresh_name(self, uid: str) -> None:
        self._call("board_refresh_name", uid)


def _named(scan_id: str | None) -> tuple[str, ...]:
    return () if scan_id is None else (scan_id,)
