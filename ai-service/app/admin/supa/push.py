"""Push on Supabase (ADR-0049): the same pushes and caps as app/admin/push.py,
with devices in ``push_devices`` / ``push_cells`` in place of FCM topics, sent
straight to APNs (token auth, a .p8 key) so no Google service is involved.

Android devices have no sender here yet: they are skipped and counted
(ADR-0049 § push; the beta is iOS, ADR-0017)."""

from __future__ import annotations

import logging
import threading
import time
from pathlib import Path
from typing import Any

from app.admin.push import (
    DOG_NOTE,
    DOG_NOTE_PER_DAY,
    DOG_SCANNED,
    DOG_SCANNED_PER_DAY,
    NEAR_NEW,
    NEAR_NEW_PER_DAY,
    NEAR_SEEN,
    NEAR_SEEN_PER_DAY,
    NOTE_REPLY,
    NOTE_REPLY_PER_DAY,
    UNNAMED,
    Push,
    _name,
)
from app.admin.supa.db import Db

logger = logging.getLogger(__name__)


class ApnsSender:
    """``to_tokens`` over HTTP/2 to APNs; returns the tokens APNs says are gone."""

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
        for t in tokens:
            try:
                r = self._http.post(f"{self._host}/3/device/{t}", json=body, headers=headers)
            except Exception as exc:  # noqa: BLE001 — one device, logged
                logger.warning("apns: send failed (%s)", type(exc).__name__)
                continue
            if r.status_code == 200:
                continue
            reason = _reason(r)
            if r.status_code == 410 or reason in (
                "BadDeviceToken",
                "Unregistered",
                "DeviceTokenNotForTopic",
            ):
                dead.append(t)
            else:
                logger.warning("apns: %s %s", r.status_code, reason)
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

    def dog_picked(self, dog_id: str) -> None:
        try:
            self._dog_picked(dog_id)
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

    def _cell_user_tokens(self, kind: str, cell: str) -> dict[str, list[str]]:
        rows = self._db.all(
            "select d.user_id::text, c.token from push_cells c join push_devices d using (token)"
            " where c.kind = %s and c.cell = %s and d.platform = 'ios' order by 1, 2",
            (kind, cell),
        )
        by_user: dict[str, list[str]] = {}
        for uid, token in rows:
            by_user.setdefault(uid, []).append(token)
        return by_user

    def _send(self, tokens: list[str], push: Push) -> None:
        if not tokens:
            return
        dead = self._sender.to_tokens(tokens, push)
        if dead:
            self._db.one("delete from push_devices where token = any(%s)", (dead,))
            logger.info("push: removed %d dead token(s)", len(dead))

    def _dog_added(self, dog_id: str) -> str | None:
        found = self._dog(dog_id)
        if found is None or found[2] is None:
            return None
        dog, _, cell = found
        assert cell is not None
        name = _name(dog)
        area = str(dog.get("area_label") or "").strip()
        title = f"New page in {area}" if area else "New page near you"
        body = (
            "Someone added a dog near your area. Say hi when you pass by."
            if name == UNNAMED
            else f"Someone added {name} near your area. Say hi when you pass by."
        )
        push = Push(NEAR_NEW, dog_id, title, body)
        tokens: list[str] = []
        for uid, user_tokens in self._cell_user_tokens(NEAR_NEW, cell).items():
            if self._take(f"{NEAR_NEW}_u_{uid}", NEAR_NEW_PER_DAY):
                tokens.extend(user_tokens)
        if not tokens:
            return None
        self._send(tokens, push)
        return f"{NEAR_NEW}_{cell}"

    def _dog_picked(self, dog_id: str) -> list[str]:
        found = self._dog(dog_id)
        if found is None:
            return []
        dog, owner, cell = found
        name, sent = _name(dog), []
        if cell is not None:
            tokens: list[str] = []
            for uid, user_tokens in self._cell_user_tokens(NEAR_SEEN, cell).items():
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


def _compose_queued(kind: str, dog_id: str | None, payload: dict[str, Any]) -> Push | None:
    raw_name = str(payload.get("dogName") or "").strip()
    name = _name({"name": raw_name})
    if kind == DOG_NOTE and dog_id:
        snippet = str(payload.get("snippet") or "").strip()
        body = f"“{snippet}”" if snippet else f"Someone left a note on {name}’s page."
        return Push(DOG_NOTE, dog_id, f"New note on {name}", body)
    if kind == NOTE_REPLY and dog_id:
        return Push(
            NOTE_REPLY,
            dog_id,
            f"Update on {name}",
            "Someone added a new note after yours.",
        )
    return None


def _take_queue_cap(db: Db, kind: str, user_id: str, dog_id: str | None) -> bool:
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
    return False


def drain_queue(db: Db, sender: Any, *, limit: int = 100) -> int:  # noqa: ANN401
    """Drain queued comment notifications (types 4 & 5) via APNs.

    Every cap is enforced atomically through ``public.push_take``. APNs collapses
    bursts on the same dog via ``apns-collapse-id`` (``<kind>_<dogId>``)."""
    rows = db.all(
        "select id, kind, user_id::text, dog_id, payload"
        " from push_queue"
        " where sent_at is null and attempts < 3 and not_before <= now()"
        " and kind in ('dogNote', 'noteReply')"
        " order by id limit %s",
        (limit,),
    )
    sent = 0
    for qid, kind, user_id, dog_id, payload in rows:
        data = payload if isinstance(payload, dict) else {}
        push = _compose_queued(kind, dog_id, data)
        if push is None:
            db.one("update push_queue set attempts = 3 where id = %s", (qid,))
            continue
        tokens = [
            r[0]
            for r in db.all(
                "select token from push_devices"
                " where user_id = %s::uuid and comments and platform = 'ios'"
                " order by 1",
                (user_id,),
            )
        ]
        if not tokens or not _take_queue_cap(db, kind, user_id, dog_id):
            db.one("update push_queue set sent_at = now() where id = %s", (qid,))
            continue
        try:
            dead = sender.to_tokens(tokens, push)
        except Exception:  # noqa: BLE001 — retry on next sweep
            logger.warning("push_queue: send failed for id=%s", qid, exc_info=True)
            db.one("update push_queue set attempts = attempts + 1 where id = %s", (qid,))
            continue
        if dead:
            db.one("delete from push_devices where token = any(%s)", (dead,))
        db.one("update push_queue set sent_at = now() where id = %s", (qid,))
        sent += 1
    return sent
