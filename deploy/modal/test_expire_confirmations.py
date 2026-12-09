"""The daily scan-confirmation upkeep (ADR-0036 § 5) on the in-memory fake."""

from __future__ import annotations

import datetime as dt
import pathlib
import re

import pytest

from expire_confirmations import (
    DELETE_FIELD,
    PENDING_DAYS,
    PLAIN_ANSWERS_CUTOFF,
    RECEIPT_GRACE,
    YES_FIELDS,
    expire_confirmations,
)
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


def test_the_scan_of_the_yeses_never_reads_the_crops(monkeypatch):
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
    assert selected == [["expireAt"], ["at"], YES_FIELDS]  # receipts: no uid, no scores
    assert "crop" not in YES_FIELDS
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


def test_a_backlog_of_confirmations_never_holds_receipts_back():
    db = _db()
    db.put("dogs/gone-owner", status="active")
    for i in range(3):
        _conf(db, f"o{i}", dog="gone-owner", status="approved")
        _receipt(db, f"r{i}", expires_in=-2 * DAY)
    run = expire_confirmations(db, now=NOW, dry_run=False, max_docs=1, log=_quiet)
    assert (run.orphans_deleted, run.receipts_deleted, run.more_remain) == (1, 3, True)
    assert _receipts(db) == []


def test_receipts_go_even_when_the_confirmations_step_fails(monkeypatch):
    original = FakeCollection.stream

    def stream(self):
        if self.id == "scanConfirmations":
            raise RuntimeError("missing index")
        return original(self)

    monkeypatch.setattr(FakeCollection, "stream", stream)
    db = _db()
    _receipt(db, "old", expires_in=-2 * DAY)
    with pytest.raises(RuntimeError):
        expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert "scanReceipts/old" not in db.docs


def test_receipts_have_a_cap_of_their_own(monkeypatch):
    monkeypatch.setattr("expire_confirmations.MAX_EXPIRED", 2)
    db = _db()
    for i in range(3):
        _receipt(db, f"r{i}", expires_in=-2 * DAY)
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.receipts_deleted == 2 and run.more_remain


def test_offers_older_than_an_hour_are_deleted():
    db = _db()
    db.put("pendingMeets/u-old", dogIds=["d"], at=NOW - dt.timedelta(minutes=61), scanId="s")
    db.put("pendingMeets/u-new", dogIds=["d"], at=NOW - dt.timedelta(minutes=9))
    dry = expire_confirmations(db, now=NOW, dry_run=True, log=_quiet)
    assert dry.offers_deleted == 1 and "pendingMeets/u-old" in db.docs
    run = expire_confirmations(db, now=NOW, dry_run=False, log=_quiet)
    assert run.offers_deleted == 1
    assert "pendingMeets/u-old" not in db.docs and "pendingMeets/u-new" in db.docs


# --- crops that teach nothing (ADR-0040) ------------------------------------


def _at(db: FakeDB, conf_id: str, created: dt.datetime, **extra: object) -> None:
    _conf(db, conf_id, status="approved")
    db.docs[f"scanConfirmations/{conf_id}"].update(createdAt=created, **extra)


def test_a_plain_yes_from_after_the_cutoff_loses_its_crop_once():
    after = PLAIN_ANSWERS_CUTOFF + DAY
    now = after + DAY
    db = _db()
    _at(db, "owner-yes", after)
    _at(db, "at-cutoff", PLAIN_ANSWERS_CUTOFF)
    _at(db, "before", PLAIN_ANSWERS_CUTOFF - dt.timedelta(seconds=1))
    _at(db, "learned", after, learned={"vector": b"v", "modelId": "m"})
    _at(db, "opted-in", after, pick={"shownCount": 1}, trainingOk=True)
    _conf(db, "waiting")
    db.docs["scanConfirmations/waiting"]["createdAt"] = after
    run = expire_confirmations(db, now=now, dry_run=False, log=_quiet)
    assert (run.crops_removed, run.rejected, run.orphans_deleted) == (2, 0, 0)
    for conf_id in ("owner-yes", "at-cutoff"):
        doc = db.docs[f"scanConfirmations/{conf_id}"]
        assert doc["crop"] is DELETE_FIELD and doc["cropRemovedAt"] == now
        assert doc["status"] == "approved"
    for conf_id in ("before", "learned", "opted-in", "waiting"):
        assert db.docs[f"scanConfirmations/{conf_id}"]["crop"] == b"jpeg"
    again = expire_confirmations(db, now=now + DAY, dry_run=False, log=_quiet)
    assert again.crops_removed == 0


def test_the_guard_does_not_stop_the_expiry_job():
    here = pathlib.Path(__file__).resolve().parent
    names = {}
    for name in ("snoutbook_ai.py", "snoutbook_upkeep.py"):
        source = (here / name).read_text()
        found = re.search(r'(?:^APP_NAME = |modal\.App\()"([a-z-]+)"', source, re.M)
        assert found is not None
        names[name] = found.group(1)
    assert names["snoutbook_ai.py"] != names["snoutbook_upkeep.py"]
    guarded, upkeep = ((here / n).read_text() for n in ("snoutbook_ai.py", "snoutbook_upkeep.py"))
    # What a stop must not take with it (sb23 launch review, B2): the report emails
    # (Apple's 24-hour duty), the held-delete purge and the recount.
    for job in ("expire_confirmations", "report_alerts", "purge_deleted", "recount_scores"):
        assert f"def {job}(" not in guarded
        assert f"def {job}(" in upkeep
    assert "schedule=" in guarded.split("def spend_guard")[0].rsplit("@app.function", 1)[1]


def test_the_workspace_has_at_most_5_crons():
    """Modal's free tier allows 5 scheduled functions across the workspace (DEPLOY.md)."""
    here = pathlib.Path(__file__).resolve().parent
    count = sum(
        len(re.findall(r"^\s+schedule=modal\.", f.read_text(), re.M))
        for f in (here / "snoutbook_ai.py", here / "snoutbook_upkeep.py")
    )
    assert count <= 5


def test_the_cutoff_is_the_services():
    source = pathlib.Path(__file__).resolve().parents[2] / "ai-service/app/pipeline/confirmations.py"
    line = re.search(r"^PLAIN_ANSWERS_CUTOFF = dt\.datetime\((.+), tzinfo=dt\.UTC\)$",
                     source.read_text(), re.M)
    assert line is not None
    parts = [int(p) for p in line.group(1).split(",")]
    assert dt.datetime(*parts, tzinfo=dt.timezone.utc) == PLAIN_ANSWERS_CUTOFF
