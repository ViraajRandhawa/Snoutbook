"""The pack board's points (ADR-0031). One module, three callers.

- ``POST /v1/analyze`` records a *meet* when a camera scan is a confident match
  on someone else's active dog (``app/api/meets.py`` decides; this writes).
- ``POST /v1/dogs/{dogId}/photos/{photoId}/index`` records an *add* the first
  time one of a person's dogs gets a checked photo into search.
- The nightly Modal job (``deploy/modal/recount_scores.py``) recounts every
  score from the records, so whatever no longer counts (an archived or deleted
  dog, a lost race) falls away by morning.

Only the service writes any of this; ``firestore.rules`` lets clients read
``scores`` (and their own ``meets`` and ``adds``) and nothing else.

Points: add a dog +10 (at most 20 a day, India time), meet a dog +5, first
person ever to meet it +10 more, someone new meets a dog you added +3. A week
runs Monday to Sunday in India (IST); a score carries its week's numbers next to
the all-time ones and starts them again from zero on its first write of a new
week, so the "this week" board is one query on ``weekKey``.

Records:

- ``meets/{uid}_{dogId}``: ``{uid, dogId, at, week, first}``. The id makes a meet
  once per person per dog, and ``create`` (not ``set``) makes a racing second
  request fail instead of counting twice.
- ``adds/{dogId}``: ``{uid, dogId, at, week, day, counted}``. ``counted`` is false
  past the day's cap, so the cap survives a recount.
- ``pendingMeets/{uid}``: ``{dogIds, at, scanId?}``, the dogs a "Could this be…?"
  scan offered; confirming one of them within 10 minutes is a meet. With ``scanId``
  (a pick scan, ADR-0038) ``dogIds`` is empty (the dogs around would place the
  person), only the dog of that scan's stored pick counts, and the meet keeps the
  ``scanId`` so a pick that is later rejected takes it back.
- ``dogScores/{dogId}``: ``{scans, weekKey, weekScans, name, kind, updatedAt}``,
  the dog board (ADR-0044): how many people picked the dog in a quiz, at most
  once per person per day (India time). No place: the app builds its area board
  from the map pins it already reads.
- ``dogScanDays/{dogId}_{uid}``: ``{dogId, uid, day, week, at, scanId?, prev?}``,
  the last day [uid] counted for [dogId]; the once-a-day guard and "others this
  week". ``scanId`` is the pick that counted it and ``prev`` the mark it replaced,
  so "Not {name}?" can put the mark back as it was.
- ``scores/{uid}``: ``{points, met, added, weekKey, weekPoints, weekMet,
  weekAdded, name?, hadHiddenName?, addDay, addDayCount, updatedAt}``. ``name``
  is the person's own name (``users/{uid}.displayName``), copied on every write
  and every night; round 8 (R12) dropped the generated names, so a person who
  never named themselves has no ``name`` and no row. ``hadHiddenName`` marks someone
  who had kept their name off the board before (the old ``showName`` flag, which
  the first write after round 7 removes) so the app can tell them once.

"Not {name}?" (round 8): for ten minutes after a pick, the picker can take it
back (``undo_pick``). The confirmation is deleted, and with it whatever that pick
counted: the meet and all its points (theirs, the first-meet bonus, the owner's),
the dog board's count and its once-a-day mark. The offer opens again so the next
pick of the same scan counts as if it were the first.

It never reads or logs photos, notes or places: only ids, counts and display
names.

Standalone on purpose, like ``dog_purge.py``: no ``app`` imports, so the Modal
image carries it as a single file and the tests run it on an in-memory fake.
"""

# ruff: noqa: ANN401 — takes the Admin SDK client or the tests' fake; both duck-typed.
from __future__ import annotations

import datetime as dt
from dataclasses import dataclass
from typing import Any

try:  # the real filter when the Admin SDK is installed
    from google.cloud.firestore_v1 import FieldFilter
except ImportError:  # tests: same attributes, nothing else needed

    @dataclass(frozen=True)
    class FieldFilter:  # type: ignore[no-redef]
        field_path: str
        op_string: str
        value: Any


IST = dt.timezone(dt.timedelta(hours=5, minutes=30), "IST")

ADD = 10
MEET = 5
FIRST_MEET = 10
MET_YOUR_DOG = 3
ADDS_PER_DAY = 20
# "Could this be…?" has to be answered while the scan is fresh.
OFFER_TTL = dt.timedelta(minutes=10)


@dataclass(frozen=True)
class DogScan:
    """What one counted pick did for the dog board: how many other people picked
    the same dog this week, and whether nobody else had."""

    week_pickers: int
    first_this_week: bool


# "Not {name}?" stays for as long as an offer would.
UNDO_TTL = OFFER_TTL


@dataclass(frozen=True)
class Undo:
    """What one "Not {name}?" took back: the dog and the picker's points."""

    dog_id: str
    points: int


@dataclass(frozen=True)
class Meet:
    dog_id: str
    points: int
    first: bool


@dataclass(frozen=True)
class Offer:
    """Dogs a scan offered; ``scan_id`` only when the scan asks for a pick."""

    scan_id: str | None = None


def week_key(now: dt.datetime) -> str:
    """ISO week in India time, e.g. ``2026-W47``. Sorts as text."""
    iso = now.astimezone(IST).isocalendar()
    return f"{iso.year}-W{iso.week:02d}"


def day_key(now: dt.datetime) -> str:
    return now.astimezone(IST).date().isoformat()


# The words of the generated names rounds 1-7 gave people with no name of
# their own ("Warm Buddy"). Round 8 shows only real names (R12): one of these
# in a users doc means the person never chose a name.
_ADJECTIVES = frozenset((
    "Sunny", "Cosy", "Kind", "Happy", "Gentle", "Brave", "Merry", "Snug",
    "Warm", "Cheery", "Quiet", "Sleepy", "Lucky", "Breezy", "Toasty", "Jolly",
))  # fmt: skip
_NOUNS = frozenset((
    "Neighbour", "Friend", "Pal", "Buddy", "Walker", "Sidekick", "Human",
    "Companion", "Wanderer", "Regular", "Visitor", "Local",
))  # fmt: skip
UNNAMED = ("someone", "a neighbour")


def is_generated_name(name: str) -> bool:
    """True for an old generated name ("Warm Buddy") or a stand-in ("Someone")."""
    words = name.split()
    if len(words) == 2 and words[0] in _ADJECTIVES and words[1] in _NOUNS:
        return True
    return name.strip().lower() in UNNAMED


def real_name(name: object) -> str | None:
    """[name] trimmed, or None if it is empty or not a name a person chose."""
    if not isinstance(name, str):
        return None
    name = " ".join(name.split())
    return name if name and not is_generated_name(name) else None


def board_name(uid: str, user: dict[str, Any] | None) -> str | None:
    """How [uid] shows on the board (R12): the name they set (``users/{uid}.
    displayName``, which the app fills from Apple or Google when they never
    typed one), else None: such a score counts but has no row until they name
    themselves (the app asks before the first add or pick). Never "Someone",
    never a generated name."""
    del uid  # kept for the call sites: the name is the user doc's alone
    return real_name((user or {}).get("displayName"))


def named(score: dict[str, Any], name: str | None) -> dict[str, Any]:
    """[score] with [name] (no ``name`` at all when None), and the old
    hidden-name flag turned into ``hadHiddenName`` (anything but
    ``showName: true`` was hidden)."""
    s = dict(score)
    if "showName" in s and s.pop("showName") is not True:
        s["hadHiddenName"] = True
    if name is None:
        s.pop("name", None)
    else:
        s["name"] = name
    return s


def _name_of(db: Any, uid: str) -> str | None:
    return board_name(uid, _data(db.collection("users").document(uid)))


KEEP: object = object()
"""[bumped]'s default: leave the score's name as it is."""


def bumped(
    score: dict[str, Any] | None,
    now: dt.datetime,
    *,
    points: int = 0,
    met: int = 0,
    added: int = 0,
    name: str | None | object = KEEP,
) -> dict[str, Any]:
    """[score] with these added, its week started again if it is a new one, and
    [name] on it unless it is [KEEP] (None takes the name off)."""
    s = dict(score or {})
    week = week_key(now)
    if s.get("weekKey") != week:
        s.update(weekKey=week, weekPoints=0, weekMet=0, weekAdded=0)
    for key, n in (("points", points), ("met", met), ("added", added)):
        s[key] = int(s.get(key) or 0) + n
        week_name = "week" + key.capitalize()
        s[week_name] = int(s.get(week_name) or 0) + n
    if name is not KEEP:
        s = named(s, name if isinstance(name, str) else None)
    s["updatedAt"] = now
    return s


def _data(ref: Any) -> dict[str, Any] | None:
    snap = ref.get()
    return (snap.to_dict() or {}) if snap.exists else None


def record_meet(
    db: Any,
    uid: str,
    dog_id: str,
    owner_uid: str | None,
    *,
    scan_id: str | None = None,
    now: dt.datetime | None = None,
) -> Meet | None:
    """A first meet of [dog_id] by [uid], or None if they had met it already.

    The caller has checked the rest (a confident camera match on an active dog
    that isn't theirs). 6 reads (2 for names) and 3 writes: the meet, their
    score, the owner's score.
    """
    now = now or dt.datetime.now(dt.UTC)
    if not uid or uid == owner_uid:
        return None
    meet = db.collection("meets").document(f"{uid}_{dog_id}")
    if meet.get().exists:
        return None
    earlier = db.collection("meets").where(filter=FieldFilter("dogId", "==", dog_id)).limit(1)
    first = not list(earlier.stream())
    points = MEET + (FIRST_MEET if first else 0)

    batch = db.batch()
    record = {"uid": uid, "dogId": dog_id, "at": now, "week": week_key(now), "first": first}
    if scan_id is not None:
        record["scanId"] = scan_id
    batch.create(meet, record)
    mine = db.collection("scores").document(uid)
    batch.set(mine, bumped(_data(mine), now, points=points, met=1, name=_name_of(db, uid)))
    if owner_uid:
        theirs = db.collection("scores").document(owner_uid)
        batch.set(
            theirs,
            bumped(_data(theirs), now, points=MET_YOUR_DOG, name=_name_of(db, owner_uid)),
        )
    batch.commit()
    return Meet(dog_id=dog_id, points=points, first=first)


def record_add(db: Any, uid: str, dog_id: str, *, now: dt.datetime | None = None) -> int | None:
    """Points for [uid] adding [dog_id]: 10, or 0 past the day's cap; None when
    the dog was counted before (every later photo of it lands here)."""
    now = now or dt.datetime.now(dt.UTC)
    add = db.collection("adds").document(dog_id)
    if add.get().exists:
        return None
    mine = db.collection("scores").document(uid)
    score = _data(mine) or {}
    today = day_key(now)
    count = int(score.get("addDayCount") or 0) if score.get("addDay") == today else 0
    counted = count < ADDS_PER_DAY

    batch = db.batch()
    batch.create(
        add,
        {
            "uid": uid,
            "dogId": dog_id,
            "at": now,
            "week": week_key(now),
            "day": today,
            "counted": counted,
        },
    )
    new = bumped(
        score, now, points=ADD if counted else 0, added=1 if counted else 0, name=_name_of(db, uid)
    )
    new.update(addDay=today, addDayCount=count + 1)
    batch.set(mine, new)
    batch.commit()
    return ADD if counted else 0


def offer(
    db: Any,
    uid: str,
    dog_ids: list[str],
    scan_id: str | None = None,
    *,
    now: dt.datetime | None = None,
) -> None:
    """Remember the dogs a "Could this be…?" or pick scan offered [uid]. 1 write."""
    now = now or dt.datetime.now(dt.UTC)
    pending: dict[str, Any] = {"dogIds": dog_ids, "at": now}
    if scan_id is not None:
        pending["scanId"] = scan_id
    batch = db.batch()
    batch.set(db.collection("pendingMeets").document(uid), pending)
    batch.commit()


def close_offer(db: Any, uid: str) -> None:
    """The offer is used up. 1 delete."""
    batch = db.batch()
    batch.delete(db.collection("pendingMeets").document(uid))
    batch.commit()


def picked(db: Any, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
    """Whether [uid]'s stored pick of this scan is [dog_id], with a score under
    [below] (ADR-0038). The rules let one be created only with the numbers of the
    scan's own receipt, so the score is the service's. A dog without a score has no
    photo in search and earns nothing. 1 read."""
    doc = _data(db.collection("scanConfirmations").document(scan_id)) or {}
    score = (doc.get("scan") or {}).get("score")
    return (
        isinstance(score, int | float)
        and score < below
        and (
            doc.get("confirmerUid") == uid
            and doc.get("dogId") == dog_id
            and doc.get("answer") == "yes"
            and isinstance(doc.get("pick"), dict)
        )
    )


def area_picked(db: Any, uid: str, dog_id: str, scan_id: str) -> bool:
    """Whether [uid]'s stored pick of this scan is [dog_id] on a pick=2 scan
    (ADR-0044): the pick carries no model, so there is no score to check. 1 read."""
    doc = _data(db.collection("scanConfirmations").document(scan_id)) or {}
    pick = doc.get("pick")
    return (
        isinstance(pick, dict)
        and pick.get("modelId") is None
        and (doc.get("scan") or {}).get("score") is None
        and doc.get("confirmerUid") == uid
        and doc.get("dogId") == dog_id
        and doc.get("answer") == "yes"
    )


def dog_board_fields(dog: dict[str, Any]) -> dict[str, str]:
    """What the dog board shows of a dog: its name and street or pet."""
    name, kind = dog.get("name"), dog.get("kind")
    return {
        "name": name if isinstance(name, str) else "",
        "kind": kind if kind in ("street", "pet") else "street",
    }


def dog_on_board(dog: dict[str, Any] | None) -> bool:
    """An active dog that isn't archived: the only kind the dog board counts."""
    if not dog:
        return False
    return dog.get("status", "active") == "active" and dog.get("archivedAt") is None


def record_dog_scan(
    db: Any,
    uid: str,
    dog_id: str,
    *,
    scan_id: str | None = None,
    now: dt.datetime | None = None,
) -> DogScan | None:
    """Count [uid]'s pick of [dog_id] on the dog board (ADR-0044), or None when it
    counts nothing: not an active dog, their own dog, or counted today already.

    The caller has checked the pick. 3 reads (+1 per other picker this week) and
    2 writes. Like the people board, two racing picks of one dog can lose one
    increment; nothing recounts all-time dog scans, so it stays lost (rare, and
    worth one point on a popularity list)."""
    now = now or dt.datetime.now(dt.UTC)
    dog = _data(db.collection("dogs").document(dog_id))
    if dog is None or not dog_on_board(dog) or not uid or dog.get("registeredBy") == uid:
        return None
    day, week = day_key(now), week_key(now)
    mark = db.collection("dogScanDays").document(f"{dog_id}_{uid}")
    before = _data(mark)
    if (before or {}).get("day") == day:
        return None
    this_week = (
        db.collection("dogScanDays")
        .where(filter=FieldFilter("dogId", "==", dog_id))
        .where(filter=FieldFilter("week", "==", week))
        .select(["uid"])
    )
    others = sum(1 for snap in this_week.stream() if (snap.to_dict() or {}).get("uid") != uid)

    ref = db.collection("dogScores").document(dog_id)
    score = _data(ref) or {}
    same_week = score.get("weekKey") == week
    batch = db.batch()
    record: dict[str, Any] = {"dogId": dog_id, "uid": uid, "day": day, "week": week, "at": now}
    if scan_id is not None:
        record["scanId"] = scan_id
        if before:  # one step back is all an undo needs
            record["prev"] = {k: v for k, v in before.items() if k not in ("prev", "scanId")}
    batch.set(mark, record)
    batch.set(
        ref,
        {
            "scans": int(score.get("scans") or 0) + 1,
            "weekKey": week,
            "weekScans": (int(score.get("weekScans") or 0) if same_week else 0) + 1,
            **dog_board_fields(dog),
            "updatedAt": now,
        },
    )
    batch.commit()
    return DogScan(week_pickers=others, first_this_week=others == 0)


def unbumped(
    score: dict[str, Any] | None, week: object, now: dt.datetime, *, points: int = 0, met: int = 0
) -> dict[str, Any]:
    """[score] with a meet of [week] taken back: always from the all-time
    numbers, from the week's only while it is still that week. Never below 0."""
    s = dict(score or {})
    same_week = s.get("weekKey") == week
    for key, n in (("points", points), ("met", met)):
        s[key] = max(0, int(s.get(key) or 0) - n)
        if same_week:
            week_name = "week" + key.capitalize()
            s[week_name] = max(0, int(s.get(week_name) or 0) - n)
    s["updatedAt"] = now
    return s


def undo_pick(db: Any, uid: str, scan_id: str, *, now: dt.datetime | None = None) -> Undo | None:
    """ "Not {name}?": take back [uid]'s pick of [scan_id] and all it counted, or
    None when there is nothing [uid] may take back. Only their own yes pick,
    still waiting for review, and made less than [UNDO_TTL] ago.

    Deletes the confirmation; takes back the meet this pick made (its points,
    the first-meet bonus and the owner's) and the dog board count it made (the
    mark goes back to what it was); gives back the day's confirmation it used;
    and opens the scan's offer again for what is left of its ten minutes, unless
    a newer scan's offer is there now. About 9 reads and up to 7 writes, in one
    transaction: a meet landing on the same score meanwhile is never lost, and
    two undos at once take it back once."""
    now = now or dt.datetime.now(dt.UTC)
    return _in_transaction(db, lambda tx: _undo_pick(db, tx, uid, scan_id, now))


def _in_transaction(db: Any, work: Any) -> Any:
    """[work](transaction) in a Firestore transaction, retried on contention (all
    reads before the first write). The tests' fake brings its own."""
    fake = getattr(db, "run_transaction", None)
    if fake is not None:
        return fake(work)
    from google.cloud import firestore as gcf  # the Admin SDK's own client

    return gcf.transactional(work)(db.transaction())


def _undo_pick(db: Any, tx: Any, uid: str, scan_id: str, now: dt.datetime) -> Undo | None:
    def read(ref: Any) -> dict[str, Any] | None:
        snap = ref.get(transaction=tx)
        return (snap.to_dict() or {}) if snap.exists else None

    # Every read first: a transaction refuses a read after a write.
    conf_ref = db.collection("scanConfirmations").document(scan_id)
    conf = read(conf_ref) or {}
    dog_id, at = conf.get("dogId"), conf.get("createdAt")
    if (
        not uid
        or conf.get("confirmerUid") != uid
        or conf.get("answer") != "yes"
        or not isinstance(conf.get("pick"), dict)
        or conf.get("status") != "pending"  # reviewed: it may be teaching already
        or not isinstance(dog_id, str)
        or not isinstance(at, dt.datetime)
        or not dt.timedelta(0) <= now - at <= UNDO_TTL
    ):
        return None
    meet_ref = db.collection("meets").document(f"{uid}_{dog_id}")
    meet = read(meet_ref)
    if meet is not None and meet.get("scanId") != scan_id:
        meet = None  # met before: that meet stays
    mine_ref = db.collection("scores").document(uid)
    owner = conf.get("ownerUid")
    if not (isinstance(owner, str) and owner and owner != uid):
        owner = None
    theirs_ref = db.collection("scores").document(owner) if owner else None
    mine = read(mine_ref) if meet is not None else None
    theirs = read(theirs_ref) if meet is not None and theirs_ref is not None else None
    mark_ref = db.collection("dogScanDays").document(f"{dog_id}_{uid}")
    mark = read(mark_ref)
    if mark is not None and mark.get("scanId") != scan_id:
        mark = None  # counted by another scan: not this pick's
    score_ref = db.collection("dogScores").document(dog_id)
    score = read(score_ref) if mark is not None else None
    quota_ref = db.collection("confirmQuota").document(uid)
    quota = read(quota_ref)
    pending_ref = db.collection("pendingMeets").document(uid)
    pending = read(pending_ref)
    receipt = read(db.collection("scanReceipts").document(scan_id)) or {}
    scanned = receipt.get("createdAt")
    if not isinstance(scanned, dt.datetime) or scanned > at:
        scanned = at

    tx.delete(conf_ref)
    taken = 0
    if meet is not None:
        taken = MEET + (FIRST_MEET if meet.get("first") else 0)
        tx.delete(meet_ref)
        tx.set(mine_ref, unbumped(mine, meet.get("week"), now, points=taken, met=1))
        if theirs_ref is not None:
            tx.set(theirs_ref, unbumped(theirs, meet.get("week"), now, points=MET_YOUR_DOG))
    if mark is not None:
        prev = mark.get("prev")
        if isinstance(prev, dict) and prev:
            tx.set(mark_ref, prev)
        else:
            tx.delete(mark_ref)
        if score is not None:
            same_week = score.get("weekKey") == mark.get("week")
            score["scans"] = max(0, int(score.get("scans") or 0) - 1)
            if same_week:
                score["weekScans"] = max(0, int(score.get("weekScans") or 0) - 1)
            score["updatedAt"] = now
            tx.set(score_ref, score)
    if quota is not None and quota.get("last") == scan_id and int(quota.get("count") or 0) > 0:
        tx.set(quota_ref, {**quota, "count": int(quota["count"]) - 1})
    # The pick closed the offer. Open it again only for this scan, and only for the
    # rest of the ten minutes from the scan itself (its receipt's time, which no
    # pick moves): a newer scan's offer stays, and pick, undo, pick, undo never
    # keeps a scan open longer than its first offer.
    if (pending is None or pending.get("scanId") == scan_id) and now - scanned <= OFFER_TTL:
        tx.set(pending_ref, {"dogIds": [], "at": scanned, "scanId": scan_id})
    return Undo(dog_id=dog_id, points=taken)


def find_offer(db: Any, uid: str, dog_id: str, *, now: dt.datetime | None = None) -> Offer | None:
    """[uid]'s last offer, when it was less than ten minutes ago and [dog_id] was
    in it (a pick scan's names no dog: the stored pick does)."""
    now = now or dt.datetime.now(dt.UTC)
    pending = _data(db.collection("pendingMeets").document(uid)) or {}
    at = pending.get("at")
    if not isinstance(at, dt.datetime) or now - at > OFFER_TTL or at > now:
        return None
    scan_id = pending.get("scanId")
    if scan_id is None and dog_id not in (pending.get("dogIds") or []):
        return None
    return Offer(scan_id=scan_id)


def refresh_name(db: Any, uid: str, *, now: dt.datetime | None = None) -> None:
    """Copy [uid]'s current display name onto their score (PUT /v1/board/me after
    a rename or the app's first-launch name check). Nobody is hidden (R12)."""
    now = now or dt.datetime.now(dt.UTC)
    ref = db.collection("scores").document(uid)
    score = bumped(_data(ref), now, name=_name_of(db, uid))
    batch = db.batch()
    batch.set(ref, score)
    batch.commit()
