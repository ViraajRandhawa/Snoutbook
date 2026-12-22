"""The service's door to push notifications (ADR-0044): the protocol the routes
use, the FCM implementation over ``push.py``, and an in-memory one for stub mode
and the tests. Routes call it from a background task after the response, and it
never raises: a push is a nicety, never a reason to fail a scan or an index."""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any, Protocol

from app.admin.push import FcmSender, Sender, dog_added, dog_picked

logger = logging.getLogger(__name__)


class Notifier(Protocol):
    # ``by``: who picked. Postgres leaves them out; an FCM topic can't.
    def dog_added(self, dog_id: str) -> None: ...

    def dog_picked(self, dog_id: str, by: str | None = None) -> None: ...


class FirestoreNotifier:
    def __init__(self, db: Any = None, sender: Sender | None = None) -> None:  # noqa: ANN401
        if db is None:
            from firebase_admin import firestore

            db = firestore.client()
        self._db = db
        self._sender = sender or FcmSender()

    def dog_added(self, dog_id: str) -> None:
        try:
            dog_added(self._db, self._sender, dog_id)
        except Exception:  # noqa: BLE001 — logged, never fatal
            logger.warning("push: new-dog push not sent", exc_info=True)

    def dog_picked(self, dog_id: str, by: str | None = None) -> None:
        try:
            dog_picked(self._db, self._sender, dog_id)
        except Exception:  # noqa: BLE001 — logged, never fatal
            logger.warning("push: pick push not sent", exc_info=True)


@dataclass
class RecordingNotifier:
    added: list[str] = field(default_factory=list)
    picked: list[str] = field(default_factory=list)

    def dog_added(self, dog_id: str) -> None:
        self.added.append(dog_id)

    def dog_picked(self, dog_id: str, by: str | None = None) -> None:
        self.picked.append(dog_id)


class NoNotifier:
    """Pushes switched off (``PUSH_ENABLED=false``)."""

    def dog_added(self, dog_id: str) -> None:
        pass

    def dog_picked(self, dog_id: str, by: str | None = None) -> None:
        pass
