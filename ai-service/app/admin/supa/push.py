"""Push on Supabase (ADR-0049): the same pushes and caps as app/admin/push.py,
with devices in ``push_devices`` / ``push_cells`` in place of FCM topics, sent
straight to APNs (token auth, a .p8 key) so no Google service is involved.

Android devices have no sender here yet: they are skipped and counted
(ADR-0049 § push; the beta is iOS, ADR-0017)."""

from __future__ import annotations

import datetime as dt
import logging
import re
import threading
import time
from pathlib import Path
from typing import Any

from app.admin.name_filter import is_blocked
from app.admin.push import (
    CHECK_IN,
    DOG_NOTE,
    DOG_NOTE_PER_DAY,
    DOG_SCANNED,
    DOG_SCANNED_PER_DAY,
    IST,
    NEAR_NEW,
    NEAR_NEW_PER_DAY,
    NEAR_SEEN,
    NEAR_SEEN_PER_DAY,
    NOTE_REPLY,
    NOTE_REPLY_PER_DAY,
    UNNAMED,
    WEEKLY_RECAP,
    Push,
    _name,
)
from app.admin.supa.db import Db

logger = logging.getLogger(__name__)


class PushNotSent(RuntimeError):
    """No phone got it and at least one might have: worth another try. ``dead``:
    the tokens APNs said are gone meanwhile."""

    def __init__(self, why: str, dead: list[str]) -> None:
        super().__init__(why)
        self.dead = dead


class ApnsSender:
    """``to_tokens`` over HTTP/2 to APNs; returns the tokens APNs says are gone, or
    raises ``PushNotSent``. Once one phone has it, it counts as sent: a second try
    would show it there twice."""

    HOSTS = {False: "https://api.push.apple.com", True: "https://api.sandbox.push.apple.com"}
    TOKEN_SECONDS = 50 * 60  # APNs wants a fresh provider token at least hourly

    def __init__(
        self,
        key_pem: str,
        key_id: str,
        team_id: str,
        topic: str,
        *,
        sandbox: bool = False,
        client: Any = None,  # noqa: ANN401
    ) -> None:  # noqa: ANN401
        import httpx

        self._key, self._key_id, self._team, self._topic = key_pem, key_id, team_id, topic
        self._host = self.HOSTS[sandbox]
        self._http = client or httpx.Client(http2=True, timeout=10.0)
        self._jwt: tuple[str, float] | None = None
        self._lock = threading.Lock()

    @classmethod
    def from_settings(cls, s: Any) -> ApnsSender | None:  # noqa: ANN401 — Settings
        if not (s.apns_key_file and s.apns_key_id and s.apns_team_id):
            return None
        return cls(
            Path(s.apns_key_file).read_text(encoding="utf-8"),
            s.apns_key_id,
            s.apns_team_id,
            s.apns_topic,
            sandbox=s.apns_sandbox,
        )

    def _token(self) -> str:
        import jwt

        with self._lock:
            now = time.time()
            if self._jwt is None or now - self._jwt[1] > self.TOKEN_SECONDS:
                token = jwt.encode(
                    {"iss": self._team, "iat": int(now)},
                    self._key,
                    algorithm="ES256",
                    headers={"kid": self._key_id},
                )
                self._jwt = (token, now)
            return self._jwt[0]

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        body = {
            "aps": {
                "alert": {"title": push.title, "body": push.body},
                "sound": "default",
                "thread-id": push.channel,
            },
            **push.data,
        }
        headers = {
            "authorization": f"bearer {self._token()}",
            "apns-topic": self._topic,
            "apns-push-type": "alert",
            "apns-collapse-id": f"{push.kind}_{push.dog_id or 'you'}"[:64],
        }
        dead = []
        delivered, failed = False, ""
        for t in tokens:
            try:
                r = self._http.post(f"{self._host}/3/device/{t}", json=body, headers=headers)
            except Exception as exc:  # noqa: BLE001 — one device, logged
                failed = type(exc).__name__
                logger.warning("apns: send failed (%s)", failed)
                continue
            if r.status_code == 200:
                delivered = True
                continue
            reason = _reason(r)
            if r.status_code == 410 or reason in (
                "BadDeviceToken",
                "Unregistered",
                "DeviceTokenNotForTopic",
            ):
                dead.append(t)
            else:
                failed = f"{r.status_code} {reason}"
                logger.warning("apns: %s", failed)
        if failed and not delivered:
            raise PushNotSent(failed, dead)
        return dead


def _reason(r: Any) -> str:  # noqa: ANN401
    try:
        return str(r.json().get("reason", ""))
    except Exception:  # noqa: BLE001
        return ""


class SupabaseNotifier:
    def __init__(self, db: Db, sender: Any) -> None:  # noqa: ANN401 — ApnsSender-like
        self._db, self._sender = db, sender

    def dog_added(self, dog_id: str) -> None:
        try:
            self._dog_added(dog_id)
        except Exception:  # noqa: BLE001 — logged, never fatal
            logger.warning("push: new-dog push not sent", exc_info=True)

    def dog_picked(self, dog_id: str, by: str | None = None) -> None:
        try:
            self._dog_picked(dog_id, by)
        except Exception:  # noqa: BLE001 — logged, never fatal
            logger.warning("push: pick push not sent", exc_info=True)

    # -- as app/admin/push.py --------------------------------------------------

    def _dog(self, dog_id: str) -> tuple[dict[str, Any], str | None, str | None] | None:
        """(dog, owner, 5-letter cell) of an active dog, or None."""
        row = self._db.all(
            "select d.name, d.registered_by::text, left(p.cell, 5), d.area_label from dogs d"
            " left join map_pins p on p.dog_id = d.id"
            " where d.id = %s and d.status = 'active' and d.archived_at is null",
            (dog_id,),
        )
        if not row:
            return None
        name, owner, cell, area = row[0]
        return {"name": name, "area_label": area}, owner, cell if cell and len(cell) == 5 else None

    def _take(self, key: str, limit: int = 1) -> bool:
        return bool(self._db.one("select public.push_take(%s, %s)", (key, limit)))

    def _cell_user_tokens(
        self, kind: str, cell: str, but: str | None = None
    ) -> dict[str, list[str]]:
        """Who asked for ``kind`` around ``cell``, without ``but``: whoever did it."""
        rows = self._db.all(
            "select d.user_id::text, c.token from push_cells c join push_devices d using (token)"
            " where c.kind = %s and c.cell = %s and d.platform = 'ios' order by 1, 2",
            (kind, cell),
        )
        by_user: dict[str, list[str]] = {}
        for uid, token in rows:
            if uid != but:
                by_user.setdefault(uid, []).append(token)
        return by_user

    def _send(self, tokens: list[str], push: Push) -> None:
        if not tokens:
            return
        try:
            dead = self._sender.to_tokens(tokens, push)
        except PushNotSent as exc:  # no queue here: whoever is next still gets theirs
            logger.warning("push: %s not sent (%s)", push.kind, exc)
            dead = exc.dead
        if dead:
            self._db.one("delete from push_devices where token = any(%s)", (dead,))
            logger.info("push: removed %d dead token(s)", len(dead))

    def _dog_added(self, dog_id: str) -> str | None:
        found = self._dog(dog_id)
        if found is None or found[2] is None:
            return None
        dog, owner, cell = found
        assert cell is not None
        name = _name(dog)
        area = _area(dog.get("area_label"))
        title = f"New page in {area}" if area else "New page near you"
        body = (
            "Someone added a dog near your area. Say hi when you pass by."
            if name == UNNAMED
            else f"Someone added {name} near your area. Say hi when you pass by."
        )
        push = Push(NEAR_NEW, dog_id, title, body)
        tokens: list[str] = []
        for uid, user_tokens in self._cell_user_tokens(NEAR_NEW, cell, owner).items():
            if self._take(f"{NEAR_NEW}_u_{uid}", NEAR_NEW_PER_DAY):
                tokens.extend(user_tokens)
        if not tokens:
            return None
        self._send(tokens, push)
        return f"{NEAR_NEW}_{cell}"

    def _dog_picked(self, dog_id: str, by: str | None = None) -> list[str]:
        found = self._dog(dog_id)
        if found is None:
            return []
        dog, owner, cell = found
        name, sent = _name(dog), []
        if cell is not None:
            tokens: list[str] = []
            for uid, user_tokens in self._cell_user_tokens(NEAR_SEEN, cell, by).items():
                if self._take(f"{NEAR_SEEN}_u_{uid}", NEAR_SEEN_PER_DAY):
                    tokens.extend(user_tokens)
            if tokens:
                push = Push(
                    NEAR_SEEN,
                    dog_id,
                    f"{name} was seen nearby",
                    f"Another neighbour spotted {name} in your area today.",
                )
                self._send(tokens, push)
                sent.append(f"{NEAR_SEEN}_{cell}")
        if owner:
            tokens = [
                r[0]
                for r in self._db.all(
                    "select token from push_devices where user_id = %s::uuid and dog_scanned"
                    " and platform = 'ios' order by 1",
                    (owner,),
                )
            ]
            if tokens and self._take(f"{DOG_SCANNED}_u_{owner}", DOG_SCANNED_PER_DAY):
                self._send(
                    tokens,
                    Push(
                        DOG_SCANNED,
                        dog_id,
                        f"Someone met {name}",
                        f"A neighbour checked in on {name}’s page.",
                    ),
                )
                sent.append(DOG_SCANNED)
        return sent


QUIET_START_MINUTES = 21 * 60  # 21:00 IST
QUIET_END_MINUTES = 8 * 60 + 30  # 08:30 IST
NON_URGENT_KINDS = (CHECK_IN, WEEKLY_RECAP)
# Apple down or our key refused: each row has three tries, so don't spend them all on it.
GIVE_UP_AFTER = 5


def next_allowed_ist(now: dt.datetime) -> dt.datetime | None:
    """Return the next UTC timestamp at 08:30 IST if ``now`` falls inside quiet
    hours (21:00–08:30 IST), otherwise ``None``."""
    local = now.astimezone(IST)
    minutes = local.hour * 60 + local.minute
    if minutes >= QUIET_START_MINUTES:
        target = (local + dt.timedelta(days=1)).replace(hour=8, minute=30, second=0, microsecond=0)
        return target.astimezone(dt.UTC)
    if minutes < QUIET_END_MINUTES:
        target = local.replace(hour=8, minute=30, second=0, microsecond=0)
        return target.astimezone(dt.UTC)
    return None


# A web address, an email address, or ten digits with little between them: a phone number.
# "M.G.Road" and a PIN code are place names.
_NOT_A_PLACE = re.compile(
    r"://|www\.|@|\w\.(?:com|net|org|in|co|io|me|ly|app|xyz|info|shop|store|site|online|link)\b"
    r"|\d(?:\D{0,3}\d){9}",
    re.IGNORECASE,
)


def _area(label: Any) -> str:  # noqa: ANN401
    """An area's name for a push to other people. Anyone who adds a dog types it, so it
    is left out ("near you") when it holds a refused word or something to call or open."""
    text = str(label or "").strip()
    return "" if is_blocked(text) or _NOT_A_PLACE.search(text) else text


def _compose_queued(kind: str, dog_id: str | None, payload: dict[str, Any]) -> Push | None:
    raw_name = str(payload.get("dogName") or "").strip()
    name = _name({"name": raw_name})
    if kind == DOG_NOTE and dog_id:
        snippet = str(payload.get("snippet") or "").strip()
        if is_blocked(snippet):
            snippet = ""
        body = f"“{snippet}”" if snippet else f"Someone left a note on {name}’s page."
        return Push(DOG_NOTE, dog_id, f"New note on {name}", body)
    if kind == NOTE_REPLY and dog_id:
        return Push(
            NOTE_REPLY,
            dog_id,
            f"Update on {name}",
            "Someone added a new note after yours.",
        )
    if kind == CHECK_IN and dog_id:
        return Push(
            CHECK_IN,
            dog_id,
            f"How is {name} doing?",
            "No one has logged a sighting in 2 weeks. Drop a quick note if you’ve seen them.",
        )
    if kind == WEEKLY_RECAP:
        spotted = int(payload.get("spotted") or 0)
        added = int(payload.get("added") or 0)
        if spotted + added <= 0:
            return None
        area = _area(payload.get("area"))
        # "near": the counts are for an area of about 5 km, and its name is that of one
        # dog's place, which may be a single landmark ("Mandi House").
        where = f"near {area or 'you'}"
        parts = []
        if spotted > 0:
            parts.append(f"{spotted} dog spotted" if spotted == 1 else f"{spotted} dogs spotted")
        if added > 0:
            parts.append(f"{added} new page added" if added == 1 else f"{added} new pages added")
        return Push(
            WEEKLY_RECAP,
            "",
            "Your street this week",
            f"{' and '.join(parts)} {where}.",
            route="/you",
        )
    return None


def _take_queue_cap(
    db: Db, kind: str, user_id: str, dog_id: str | None, *, now: dt.datetime
) -> bool:
    if kind == DOG_NOTE and dog_id:
        return bool(
            db.one(
                "select public.push_take(%s, %s)",
                (f"{DOG_NOTE}_{dog_id}", DOG_NOTE_PER_DAY),
            )
        )
    if kind == NOTE_REPLY and dog_id:
        return bool(
            db.one(
                "select public.push_take(%s, %s)",
                (f"{NOTE_REPLY}_{dog_id}_{user_id}", NOTE_REPLY_PER_DAY),
            )
        )
    iso = now.astimezone(IST).isocalendar()
    week = f"{iso.year}W{iso.week:02d}"
    if kind == CHECK_IN and dog_id:
        bucket14 = f"{iso.year}B{iso.week // 2:02d}"
        dog_ok = bool(
            db.one("select public.push_take(%s, %s)", (f"{CHECK_IN}_d_{bucket14}_{dog_id}", 1))
        )
        user_ok = bool(
            db.one("select public.push_take(%s, %s)", (f"{CHECK_IN}_w_{week}_{user_id}", 1))
        )
        return dog_ok and user_ok
    if kind == WEEKLY_RECAP:
        return bool(
            db.one("select public.push_take(%s, %s)", (f"{WEEKLY_RECAP}_w_{week}_{user_id}", 1))
        )
    return False


def drain_queue(
    db: Db,
    sender: Any,  # noqa: ANN401
    *,
    now: dt.datetime | None = None,
    limit: int = 1000,
    budget: float = 600.0,
) -> int:
    """Drain queued notifications (types 4–7) via APNs, notes first: a Monday's
    recaps come in all at once. What ``budget`` seconds don't reach waits for the
    next run (every half hour).

    Every cap is enforced atomically through ``public.push_take``. Non-urgent
    pushes (types 6–7) are deferred during quiet hours (21:00–08:30 IST). APNs
    collapses bursts on the same dog via ``apns-collapse-id``."""
    at = now or dt.datetime.now(dt.UTC)
    defer_to = next_allowed_ist(at)
    rows = db.all(
        "select id, kind, user_id::text, dog_id, payload, attempts"
        " from push_queue"
        " where sent_at is null and attempts < 3 and not_before <= now()"
        " order by kind = any(%s), id limit %s",
        (list(NON_URGENT_KINDS), limit),
    )
    sent = 0
    stop = time.monotonic() + budget
    failing = 0  # sends in a row that did not go out
    for qid, kind, user_id, dog_id, payload, attempts in rows:
        if time.monotonic() > stop:
            logger.warning("push_queue: out of time, the rest goes with the next run")
            break
        if failing >= GIVE_UP_AFTER:
            logger.warning(
                "push_queue: %d sends in a row failed, the rest keeps its tries", failing
            )
            break
        if kind in NON_URGENT_KINDS and defer_to is not None:
            db.one("update push_queue set not_before = %s where id = %s", (defer_to, qid))
            continue
        data = payload if isinstance(payload, dict) else {}
        if note := data.get("commentId"):  # its words as they are now; deleted: no push
            words = db.one(
                "select left(body, 140) from comments where id = %s and deleted_at is null", (note,)
            )
            data = {**data, "snippet": words}
            if not words:
                db.one("update push_queue set sent_at = now() where id = %s", (qid,))
                continue
        push = _compose_queued(kind, dog_id, data)
        if push is None:
            db.one("update push_queue set sent_at = now() where id = %s", (qid,))
            continue
        pref_col = "weekly" if kind in NON_URGENT_KINDS else "comments"
        tokens = [
            r[0]
            for r in db.all(
                "select token from push_devices"
                f" where user_id = %s::uuid and {pref_col} and platform = 'ios'"
                " order by 1",
                (user_id,),
            )
        ]
        # A second try has its place under the cap from the first.
        if not tokens or not (attempts or _take_queue_cap(db, kind, user_id, dog_id, now=at)):
            db.one("update push_queue set sent_at = now() where id = %s", (qid,))
            continue
        # Counted before it goes: a row can't be sent without using up a try.
        db.one("update push_queue set attempts = attempts + 1 where id = %s", (qid,))
        delivered = True
        try:
            dead = sender.to_tokens(tokens, push)
        except PushNotSent as exc:  # retry on next sweep
            logger.warning("push_queue: send failed for id=%s (%s)", qid, exc)
            dead, delivered = exc.dead, False
            failing += 1
        except Exception:  # noqa: BLE001 — retry on next sweep
            logger.warning("push_queue: send failed for id=%s", qid, exc_info=True)
            failing += 1
            continue
        if dead:
            db.one("delete from push_devices where token = any(%s)", (dead,))
        if delivered:
            failing = 0
            db.one("update push_queue set sent_at = now() where id = %s", (qid,))
            sent += 1
    return sent
