"""The Supabase backend (ADR-0049): Postgres, Storage, Auth and APNs behind
``BACKEND=supabase``. Each module mirrors a Firebase one: ``store`` the
AdminStore, ``board`` the pack board, ``eraser`` the dog eraser, ``push`` the
notifier, ``auth`` the token check. The SQL they call lives in
``supabase/migrations`` and is tested there (pgTAP)."""

from __future__ import annotations

import threading
from typing import Any

_lock = threading.Lock()
_shared: dict[str, Any] = {}


def shared(settings: Any) -> tuple[Any, Any]:  # noqa: ANN401 — Settings; (Db, Storage)
    """The process's one Db and Storage client, made on first use."""
    from app.admin.supa.db import Db
    from app.admin.supa.storage import Storage

    with _lock:
        if not _shared:
            _shared["db"] = Db.from_file(settings.supabase_db_url_file)
            _shared["storage"] = Storage.from_settings(
                settings.supabase_url, settings.supabase_service_key_file
            )
        return _shared["db"], _shared["storage"]
