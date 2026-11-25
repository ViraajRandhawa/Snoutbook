"""The daily scan-confirmation upkeep (ADR-0036 § 5) on the in-memory fake."""

from __future__ import annotations

import datetime as dt

from expire_confirmations import DELETE_FIELD, PENDING_DAYS, RECEIPT_GRACE, expire_confirmations
from test_purge_deleted import NOW, FakeCollection, FakeDB

DAY = dt.timedelta(days=1)


def _conf(db: FakeDB, conf_id: str, *, dog: str = "d", owner: str = "u-owner",
          answer: str = "yes", status: str = "pending", age_days: float = 1) -> None:
    db.put(f"scanConfirmations/{conf_id}", dogId=dog, ownerUid=owner, confirmerUid="u-c",
           answer=answer, status=status, crop=b"jpeg" if answer == "yes" else None,
           createdAt=NOW - age_days * DAY)


def _db() -> FakeDB:
    db = FakeDB()
    db.put("dogs/d", registeredBy="u-owner", status="active")
    return db


def _quiet(_: str) -> None:
    pass


def test_a_pending_yes_older_than_30_days_is_auto_rejected_and_loses_its_crop():
    db = _db()
    _conf(db, "old", age_days=PENDING_DAYS + 0.5)
    _conf(db, "young", age_days=PENDING_DAYS - 0.5)
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.rejected == 1 and run.orphans_deleted == 0
    old = db.docs["scanConfirmations/old"]
    assert old["status"] == "rejected" and old["reviewedBy"] == "auto"
    assert old["reviewedAt"] == NOW and old["crop"] is DELETE_FIELD
    assert db.docs["scanConfirmations/young"]["status"] == "pending"


def test_reviewed_confirmations_are_never_auto_rejected():
    db = _db()
    _conf(db, "a", status="approved", age_days=90)
    _conf(db, "r", status="rejected", age_days=90)
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.rejected == 0
    assert db.docs["scanConfirmations/a"]["status"] == "approved"


def test_a_yes_whose_dog_lost_its_owner_is_deleted():
    db = _db()
    db.put("dogs/gone-owner", status="active")  # de-attributed: no registeredBy
    db.put("dogs/new-owner", registeredBy="u-other", status="active")
    _conf(db, "keep", status="approved")
    _conf(db, "deattributed", dog="gone-owner", status="approved")
    _conf(db, "transferred", dog="new-owner", status="approved")
    _conf(db, "no-dog", dog="missing", status="approved")
    _conf(db, "a-no", dog="gone-owner", answer="no", status="approved")
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.orphans_deleted == 3
    left = sorted(p.split("/")[1] for p in db.docs if p.startswith("scanConfirmations/"))
    assert left == ["a-no", "keep"]


def test_the_orphan_scan_reads_two_fields_never_the_crops(monkeypatch):
    selected: list[list[str]] = []
    original = FakeCollection.select

    def spy(self, field_paths):
        selected.append(list(field_paths))
        return original(self, field_paths)

    monkeypatch.setattr(FakeCollection, "select", spy)
    db = _db()
    db.put("dogs/gone-owner", status="active")
    _conf(db, "keep", status="approved")
    _conf(db, "orphan", dog="gone-owner", status="approved")
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert selected == [["dogId", "ownerUid"], ["expireAt"]]  # receipts: no uid, no scores
    assert run.orphans_deleted == 1
    assert "scanConfirmations/keep" in db.docs


def test_an_orphan_that_is_also_stale_is_deleted_not_rejected():
    db = _db()
    _conf(db, "both", dog="missing", age_days=PENDING_DAYS + 5)
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert (run.rejected, run.orphans_deleted) == (0, 1)
    assert "scanConfirmations/both" not in db.docs


def test_dry_run_writes_nothing_and_says_what_it_would_do():
    db = _db()
    _conf(db, "old", age_days=PENDING_DAYS + 1)
    _conf(db, "orphan", dog="missing", status="approved")
    before = dict(db.docs)
    lines: list[str] = []
    run = expire_confirmations(db, now=NOW, log=lines.append)
    assert db.docs == before and db.commits == []
    assert (run.rejected, run.orphans_deleted) == (1, 1)
    assert "DRY RUN" in lines[-1] and "would auto-reject 1" in lines[-1]


def test_a_run_is_capped_and_says_more_remain():
    db = _db()
    for i in range(5):
        _conf(db, f"old{i}", age_days=PENDING_DAYS + 1)
    run = expire_confirmations(db, now=NOW, dry_run=False, max_docs=3, log=_quiet)
    assert run.rejected == 3 and run.more_remain


def test_logs_carry_counts_never_uids():
    db = _db()
    _conf(db, "old", age_days=PENDING_DAYS + 1)
    lines: list[str] = []
    expire_confirmations(db, now=NOW, dry_run=False, log=lines.append)
    assert not any("u-owner" in line or "u-c" in line for line in lines)


def _receipt(db: FakeDB, scan_id: str, *, expires_in: dt.timedelta) -> None:
    db.put(f"scanReceipts/{scan_id}", uid="u-scanner", rows={"d": {"score": 0.8}},
           expireAt=NOW + expires_in)


def _receipts(db: FakeDB) -> list[str]:
    return sorted(p.split("/")[1] for p in db.docs if p.startswith("scanReceipts/"))


def test_receipts_past_their_ttl_plus_an_hour_are_deleted():
    db = _db()
    _receipt(db, "old", expires_in=-2 * DAY)
    _receipt(db, "just-over", expires_in=-(RECEIPT_GRACE + dt.timedelta(minutes=1)))
    _receipt(db, "in-grace", expires_in=-dt.timedelta(minutes=30))
    _receipt(db, "live", expires_in=dt.timedelta(hours=20))
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.receipts_deleted == 2
    assert _receipts(db) == ["in-grace", "live"]


def test_dry_run_keeps_receipts_and_counts_them():
    db = _db()
    _receipt(db, "old", expires_in=-2 * DAY)
    lines: list[str] = []
    run = expire_confirmations(db, now=NOW, dry_run=True, log=lines.append)
    assert run.receipts_deleted == 1
    assert _receipts(db) == ["old"]
    assert "would delete 1 expired scan receipts" in lines[-1]
    assert "u-scanner" not in lines[-1]


def test_receipts_share_the_runs_cap():
    db = _db()
    db.put("dogs/gone-owner", status="active")
    _conf(db, "orphan", dog="gone-owner", status="approved")
    for i in range(3):
        _receipt(db, f"r{i}", expires_in=-2 * DAY)
    run = expire_confirmations(db, now=NOW, dry_run=False, max_docs=2, log=_quiet)
    assert (run.orphans_deleted, run.receipts_deleted, run.more_remain) == (1, 1, True)
    assert len(_receipts(db)) == 2


def test_a_full_run_leaves_receipts_for_tomorrow():
    db = _db()
    db.put("dogs/gone-owner", status="active")
    _conf(db, "o1", dog="gone-owner", status="approved")
    _receipt(db, "old", expires_in=-2 * DAY)
    run = expire_confirmations(db, now=NOW, dry_run=False, max_docs=1, log=_quiet)
    assert (run.orphans_deleted, run.receipts_deleted, run.more_remain) == (1, 0, True)
    assert _receipts(db) == ["old"]
