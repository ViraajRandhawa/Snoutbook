"""The claim (ADR-0049, plan § 5): a Firebase user's migrated rows, moved onto the
Supabase user they now sign in as. The Firebase ID token is the proof of who they
were; it is checked here against Google's public certificates (no credentials, no
billing), like ``firebase_admin.auth.verify_id_token`` does. The SQL is
``public.claim_legacy_account``."""

from __future__ import annotations

import threading
import time
from typing import Any

CERTS = "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com"
_certs: dict[str, Any] = {}
_lock = threading.Lock()


def _google_certs(fresh: bool = False) -> dict[str, str]:
    """kid -> PEM certificate, cached for an hour (Google rotates them over days).
    ``fresh`` fetches again for a key not seen yet, at most once a minute."""
    import httpx

    with _lock:
        now = time.monotonic()
        stale = not _certs or now - _certs["at"] > 3600
        forced = _certs.get("forced")
        again = fresh and (forced is None or now - forced > 60)
        if stale or again:
            r = httpx.get(CERTS, timeout=10.0)
            r.raise_for_status()
            _certs.update(at=now, keys=r.json())
            if again:
                _certs["forced"] = now
        return dict(_certs["keys"])


def firebase_uid(token: str, project_id: str, certs: Any = _google_certs) -> str:  # noqa: ANN401
    """The uid in a valid Firebase ID token of ``project_id``; raises otherwise."""
    import jwt
    from cryptography.x509 import load_pem_x509_certificate

    kid = jwt.get_unverified_header(token).get("kid")
    pem = certs().get(kid or "")
    if not pem and certs is _google_certs:  # a key Google added within the hour
        pem = _google_certs(fresh=True).get(kid or "")
    if not pem:
        raise jwt.InvalidTokenError("unknown signing key")
    key = load_pem_x509_certificate(pem.encode()).public_key()
    claims = jwt.decode(
        token,
        key,  # type: ignore[arg-type]
        algorithms=["RS256"],
        audience=project_id,
        issuer=f"https://securetoken.google.com/{project_id}",
        options={"require": ["exp", "iat", "sub", "aud", "iss"]},
        leeway=60,
    )
    sub = claims.get("sub")
    if not isinstance(sub, str) or not sub or len(sub) > 128:
        raise jwt.InvalidTokenError("no uid")
    return sub


class Claimer:
    def __init__(self, db: Any, project_id: str) -> None:  # noqa: ANN401 — Db
        self._db = db
        self._project = project_id

    def legacy_uid(self, firebase_token: str) -> str:
        return firebase_uid(firebase_token, self._project)

    def claim(self, legacy_uid: str, new_uid: str) -> int:
        """Rows moved; 0 when there was nothing (or it was claimed already); -1 when
        the old account has a sign-in of its own (sign in with it instead)."""
        # Db.one gives the first column of the first row, already a scalar.
        return int(
            self._db.one("select public.claim_legacy_account(%s, %s)", (legacy_uid, new_uid))
        )
