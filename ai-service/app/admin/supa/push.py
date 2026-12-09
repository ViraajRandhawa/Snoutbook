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

from app.admin.push import DOG_SCANNED, NEAR_NEW, NEAR_NEW_PER_DAY, NEAR_SEEN, UNNAMED, Push, _name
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
            "apns-collapse-id": f"{push.kind}_{push.dog_id}"[:64],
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
            "select d.name, d.registered_by::text, left(p.cell, 5) from dogs d"
            " left join map_pins p on p.dog_id = d.id"
            " where d.id = %s and d.status = 'active' and d.archived_at is null",
            (dog_id,),
        )
        if not row:
            return None
        name, owner, cell = row[0]
        return {"name": name}, owner, cell if cell and len(cell) == 5 else None

    def _take(self, key: str, limit: int = 1) -> bool:
        return bool(self._db.one("select public.push_take(%s, %s)", (key, limit)))

    def _cell_tokens(self, kind: str, cell: str) -> list[str]:
        rows = self._db.all(
            "select c.token from push_cells c join push_devices d using (token)"
            " where c.kind = %s and c.cell = %s and d.platform = 'ios' order by 1",
            (kind, cell),
        )
        return [r[0] for r in rows]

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
        topic = f"{NEAR_NEW}_{cell}"
        if not self._take(topic, NEAR_NEW_PER_DAY):
            return None
        name = _name(dog)
        body = "Say hello when you meet them." if name == UNNAMED else f"Say hello to {name}."
        self._send(
            self._cell_tokens(NEAR_NEW, cell), Push(NEAR_NEW, dog_id, "New dog nearby", body)
        )
        return topic

    def _dog_picked(self, dog_id: str) -> list[str]:
        found = self._dog(dog_id)
        if found is None:
            return []
        dog, owner, cell = found
        name, sent = _name(dog), []
        if cell is not None and self._take(f"{NEAR_SEEN}_{cell}"):
            push = Push(
                NEAR_SEEN,
                dog_id,
                f"{name} was spotted near you",
                "Someone just met them. Keep an eye out.",
            )
            self._send(self._cell_tokens(NEAR_SEEN, cell), push)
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
            if tokens and self._take(f"{DOG_SCANNED}_{dog_id}"):
                self._send(
                    tokens,
                    Push(
                        DOG_SCANNED,
                        dog_id,
                        f"Someone met {name}",
                        f"{name} was picked on Snoutbook today.",
                    ),
                )
                sent.append(DOG_SCANNED)
        return sent
