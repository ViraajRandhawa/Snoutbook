"""Push notifications (ADR-0044): FCM HTTP v1 sent by this service with the
Firebase service account it already holds. No Cloud Functions.

Three kinds, each with its own switch on the phone:

- ``nearNew``: a dog was added near you. Sent to the topic ``nearNew_<gh5>`` of
  the dog's map pin, once, when its first checked photo makes it into search
  and the pack board counts the add (not past its adds-a-day cap), at most
  ``NEAR_NEW_PER_DAY`` times a day per topic: one person registering dogs in a
  loop must not reach every phone of an area each time.
- ``nearSeen``: "<name> was spotted near you". Sent to ``nearSeen_<gh5>`` after a
  counted pick, at most once a day (India time) per topic.
- ``dogScanned``: "Someone met <name>". Sent to the owner's own devices after a
  counted pick, at most once a day per dog, only when their ``dogScanned``
  setting is on.

The phone subscribes to the topics of its own geohash-5 cell and the 8 around it
for each kind it has switched on; its place never reaches the service. The
service learns a cell only from a dog's map pin, which is already shared with
every signed-in user, and uses its first five characters. A dog without a pin
(a pet with "Show on map" off) is never announced by place.

Records (no client access, ``firestore.rules``):

- ``pushTokens/{uid}``: ``{tokens: {<fcmToken>: {platform, at}}, dogScanned,
  updatedAt}``, written by the owner's phone. The service only reads it and
  removes tokens FCM says are dead.
- ``pushLimits/{key}``: ``{day, at}``, the last day a limited push went out;
  ``nearSeen_<gh5>`` and ``dogScanned_<dogId>``; ``nearNew_<gh5>`` adds
  ``count``, how many went out that day. Like the board, two racing
  picks can both send (rare, harmless). The nightly upkeep deletes old ones.

Message ``data`` is ``{type, dogId}``; the app opens the dog's profile. Nothing
about who scanned, or where, is in any push. A dog's name goes to other people
only when it passes the app's word filter (``name_filter.py``); otherwise the
push says "A dog".

Standalone like ``scoreboard.py``: no ``app`` imports, so the tests run it on
the in-memory Firestore in ``deploy/modal``.
"""

# ruff: noqa: ANN401 — takes the Admin SDK client or the tests' fake; both duck-typed.
from __future__ import annotations

import datetime as dt
import logging
import re
from dataclasses import dataclass
from typing import Any, Protocol

try:
    from google.cloud.firestore_v1 import DELETE_FIELD
except ImportError:  # tests: any unique marker will do
    DELETE_FIELD = object()

try:
    from app.admin.name_filter import is_blocked
except ImportError:  # deploy/modal's tests load this folder's files directly
    from name_filter import is_blocked  # type: ignore[no-redef]

logger = logging.getLogger(__name__)

IST = dt.timezone(dt.timedelta(hours=5, minutes=30), "IST")
NEAR_NEW, NEAR_SEEN, DOG_SCANNED = "nearNew", "nearSeen", "dogScanned"
DOG_NOTE, NOTE_REPLY = "dogNote", "noteReply"
CHECK_IN, WEEKLY_RECAP = "checkIn", "weeklyRecap"
NEAR_NEW_PER_DAY = 2  # "New page near you" pushes per user per day (India time)
NEAR_SEEN_PER_DAY = 2  # "Dog seen nearby" pushes per user per day (India time)
DOG_SCANNED_PER_DAY = 3  # "Your dog was scanned" pushes per user per day (India time)
DOG_NOTE_PER_DAY = 3  # "New note on your dog" pushes per dog per day (India time)
NOTE_REPLY_PER_DAY = 1  # "Update on <dog>" pushes per user per dog per day (India time)
UNNAMED = "A dog"
# Android notification channels the app creates (one per settings switch group).
CHANNEL = {
    NEAR_NEW: "nearby",
    NEAR_SEEN: "nearby",
    DOG_SCANNED: "dogs",
    DOG_NOTE: "notes",
    NOTE_REPLY: "notes",
    CHECK_IN: "weekly",
    WEEKLY_RECAP: "weekly",
}
_CELL = re.compile(r"^[0-9b-hjkmnp-z]{5}")  # geohash alphabet: FCM-topic safe
_SIMPLE_FIELD = re.compile(r"^[_a-zA-Z][_a-zA-Z0-9]*$")


@dataclass(frozen=True)
class Push:
    kind: str
    dog_id: str
    title: str
    body: str
    route: str | None = None

    @property
    def data(self) -> dict[str, str]:
        if self.route:
            return {"type": self.kind, "route": self.route}
        return {"type": self.kind, "dogId": self.dog_id}

    @property
    def channel(self) -> str:
        return CHANNEL[self.kind]


class Sender(Protocol):
    def to_topic(self, topic: str, push: Push) -> None: ...

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        """Send to each token; return the ones FCM says no longer exist."""
        ...


def _data(ref: Any) -> dict[str, Any] | None:
    snap = ref.get()
    return (snap.to_dict() or {}) if snap.exists else None


def _day(now: dt.datetime) -> str:
    return now.astimezone(IST).date().isoformat()


def _active_dog(db: Any, dog_id: str) -> dict[str, Any] | None:
    dog = _data(db.collection("dogs").document(dog_id))
    if not dog or dog.get("status", "active") != "active" or dog.get("archivedAt") is not None:
        return None
    return dog


def _name(dog: dict[str, Any]) -> str:
    """The dog's name for a push to other people: [UNNAMED] when it is blank or
    holds a word the app's filter refuses."""
    name = dog.get("name")
    if not isinstance(name, str) or not name.strip() or is_blocked(name):
        return UNNAMED
    return name.strip()


def pin_cell(db: Any, dog_id: str) -> str | None:
    """The geohash-5 cell of the dog's map pin, or None when it has none."""
    pin = _data(db.collection("mapPins").document(dog_id))
    cell = (pin or {}).get("cell")
    match = _CELL.match(cell) if isinstance(cell, str) else None
    return match.group(0) if match else None


def _take(db: Any, key: str, now: dt.datetime) -> bool:
    """The day's one slot for [key]: True and recorded, or False if taken."""
    ref = db.collection("pushLimits").document(key)
    day = _day(now)
    if (_data(ref) or {}).get("day") == day:
        return False
    batch = db.batch()
    batch.set(ref, {"day": day, "at": now})
    batch.commit()
    return True


def _take_upto(db: Any, key: str, now: dt.datetime, limit: int) -> bool:
    """One of the day's [limit] slots for [key]: True and counted, or False."""
    ref = db.collection("pushLimits").document(key)
    day = _day(now)
    doc = _data(ref) or {}
    count = int(doc.get("count") or 1) if doc.get("day") == day else 0
    if count >= limit:
        return False
    batch = db.batch()
    batch.set(ref, {"day": day, "count": count + 1, "at": now})
    batch.commit()
    return True


def token_field(token: str) -> str:
    """``tokens.<token>`` as a Firestore field path (tokens hold ':' and '-')."""
    if _SIMPLE_FIELD.match(token):
        return f"tokens.{token}"
    return "tokens.`" + token.replace("\\", "\\\\").replace("`", "\\`") + "`"


def dog_added(
    db: Any, sender: Sender, dog_id: str, *, now: dt.datetime | None = None
) -> str | None:
    """A new dog is in search: tell its pin's cell, within the cell's daily
    limit. Returns the topic, or None when nothing was sent."""
    now = now or dt.datetime.now(dt.UTC)
    dog = _active_dog(db, dog_id)
    cell = pin_cell(db, dog_id) if dog else None
    if dog is None or cell is None:
        return None
    topic = f"{NEAR_NEW}_{cell}"
    if not _take_upto(db, topic, now, NEAR_NEW_PER_DAY):
        return None
    name = _name(dog)
    body = "Say hello when you meet them." if name == UNNAMED else f"Say hello to {name}."
    sender.to_topic(topic, Push(NEAR_NEW, dog_id, "New dog nearby", body))
    return topic


def dog_picked(
    db: Any, sender: Sender, dog_id: str, *, now: dt.datetime | None = None
) -> list[str]:
    """A counted pick of [dog_id] (once per person per dog per day): tell its cell
    (once a day per cell) and its owner (once a day per dog). Returns what was
    sent: topics, and ``dogScanned`` for the owner."""
    now = now or dt.datetime.now(dt.UTC)
    dog = _active_dog(db, dog_id)
    if dog is None:
        return []
    name, sent = _name(dog), []
    cell = pin_cell(db, dog_id)
    if cell is not None and _take(db, f"{NEAR_SEEN}_{cell}", now):
        topic = f"{NEAR_SEEN}_{cell}"
        body = "Someone just met them. Keep an eye out."
        sender.to_topic(topic, Push(NEAR_SEEN, dog_id, f"{name} was spotted near you", body))
        sent.append(topic)
    owner = dog.get("registeredBy")
    if isinstance(owner, str) and owner and _tell_owner(db, sender, owner, dog_id, name, now):
        sent.append(DOG_SCANNED)
    return sent


def _tell_owner(
    db: Any, sender: Sender, owner: str, dog_id: str, name: str, now: dt.datetime
) -> bool:
    ref = db.collection("pushTokens").document(owner)
    doc = _data(ref) or {}
    tokens = doc.get("tokens")
    if doc.get("dogScanned") is not True or not isinstance(tokens, dict) or not tokens:
        return False
    if not _take(db, f"{DOG_SCANNED}_{dog_id}", now):
        return False
    body = f"{name} was picked on Snoutbook today."
    push = Push(DOG_SCANNED, dog_id, f"Someone met {name}", body)
    dead = sender.to_tokens(sorted(str(t) for t in tokens), push)
    if dead:
        batch = db.batch()
        batch.update(ref, {token_field(t): DELETE_FIELD for t in dead})
        batch.commit()
        logger.info("push: removed %d dead token(s)", len(dead))
    return True


class FcmSender:
    """FCM HTTP v1 through the Admin SDK (initialised by the pipeline's store)."""

    def __init__(self) -> None:
        from firebase_admin import messaging

        self._m = messaging

    def _message(self, push: Push, **target: str) -> Any:
        m = self._m
        return m.Message(
            notification=m.Notification(title=push.title, body=push.body),
            data=push.data,
            android=m.AndroidConfig(
                notification=m.AndroidNotification(
                    channel_id=push.channel, tag=f"{push.kind}_{push.dog_id}"
                )
            ),
            apns=m.APNSConfig(
                headers={"apns-collapse-id": f"{push.kind}_{push.dog_id}"},
                payload=m.APNSPayload(aps=m.Aps(sound="default")),
            ),
            **target,
        )

    def to_topic(self, topic: str, push: Push) -> None:
        self._m.send(self._message(push, topic=topic))

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        m = self._m
        result = m.send_each([self._message(push, token=t) for t in tokens])
        gone = (m.UnregisteredError, m.SenderIdMismatchError)
        return [
            t
            for t, r in zip(tokens, result.responses, strict=True)
            if not r.success and isinstance(r.exception, gone)
        ]
