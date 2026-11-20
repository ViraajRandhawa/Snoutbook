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
- ``pendingMeets/{uid}``: ``{dogIds, at}``, the dogs a "Could this be…?" scan
  offered; confirming one of them within 10 minutes is a meet.
- ``scores/{uid}``: ``{points, met, added, weekKey, weekPoints, weekMet,
  weekAdded, showName, name?, addDay, addDayCount, updatedAt}``. ``name`` is
  there only while the person has chosen to show it; otherwise the board says
  "a neighbor".

It never reads or logs photos, notes or places: only ids, counts and, for a
person who opted in, their display name.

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
class Meet:
    dog_id: str
    points: int
    first: bool


def week_key(now: dt.datetime) -> str:
    """ISO week in India time, e.g. ``2026-W47``. Sorts as text."""
    iso = now.astimezone(IST).isocalendar()
    return f"{iso.year}-W{iso.week:02d}"


def day_key(now: dt.datetime) -> str:
    return now.astimezone(IST).date().isoformat()


def bumped(
    score: dict[str, Any] | None,
    now: dt.datetime,
    *,
    points: int = 0,
    met: int = 0,
    added: int = 0,
) -> dict[str, Any]:
    """[score] with these added, its week started again if it is a new one."""
    s = dict(score or {})
    week = week_key(now)
    if s.get("weekKey") != week:
        s.update(weekKey=week, weekPoints=0, weekMet=0, weekAdded=0)
    for name, n in (("points", points), ("met", met), ("added", added)):
        s[name] = int(s.get(name) or 0) + n
        week_name = "week" + name.capitalize()
        s[week_name] = int(s.get(week_name) or 0) + n
    s.setdefault("showName", False)
    s["updatedAt"] = now
    return s


def _data(ref: Any) -> dict[str, Any] | None:
    snap = ref.get()
    return (snap.to_dict() or {}) if snap.exists else None


def record_meet(
    db: Any, uid: str, dog_id: str, owner_uid: str | None, *, now: dt.datetime | None = None
) -> Meet | None:
    """A first meet of [dog_id] by [uid], or None if they had met it already.

    The caller has checked the rest (a confident camera match on an active dog
    that isn't theirs). 4 reads and 3 writes: the meet, their score, the
    owner's score.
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
    batch.create(
        meet, {"uid": uid, "dogId": dog_id, "at": now, "week": week_key(now), "first": first}
    )
    mine = db.collection("scores").document(uid)
    batch.set(mine, bumped(_data(mine), now, points=points, met=1))
    if owner_uid:
        theirs = db.collection("scores").document(owner_uid)
        batch.set(theirs, bumped(_data(theirs), now, points=MET_YOUR_DOG))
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
    new = bumped(score, now, points=ADD if counted else 0, added=1 if counted else 0)
    new.update(addDay=today, addDayCount=count + 1)
    batch.set(mine, new)
    batch.commit()
    return ADD if counted else 0


def offer(db: Any, uid: str, dog_ids: list[str], *, now: dt.datetime | None = None) -> None:
    """Remember the dogs a "Could this be…?" scan showed [uid]. 1 write."""
    now = now or dt.datetime.now(dt.UTC)
    batch = db.batch()
    batch.set(db.collection("pendingMeets").document(uid), {"dogIds": dog_ids, "at": now})
    batch.commit()


def was_offered(db: Any, uid: str, dog_id: str, *, now: dt.datetime | None = None) -> bool:
    """Whether [dog_id] was among the dogs [uid]'s last such scan offered, and
    that scan was less than ten minutes ago."""
    now = now or dt.datetime.now(dt.UTC)
    pending = _data(db.collection("pendingMeets").document(uid)) or {}
    at = pending.get("at")
    if not isinstance(at, dt.datetime) or now - at > OFFER_TTL or at > now:
        return False
    return dog_id in (pending.get("dogIds") or [])


def set_show_name(db: Any, uid: str, show: bool, *, now: dt.datetime | None = None) -> None:
    """Show or hide [uid]'s display name on the board. Hidden is the default."""
    now = now or dt.datetime.now(dt.UTC)
    ref = db.collection("scores").document(uid)
    score = bumped(_data(ref), now)
    score["showName"] = show
    name = (_data(db.collection("users").document(uid)) or {}).get("displayName")
    if show and isinstance(name, str) and name.strip():
        score["name"] = name.strip()
    else:
        score.pop("name", None)
    batch = db.batch()
    batch.set(ref, score)
    batch.commit()
