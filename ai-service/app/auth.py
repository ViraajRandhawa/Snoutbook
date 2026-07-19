"""Request authentication — the trust boundary in one dependency.

Every route except ``/healthz`` depends on :func:`require_uid`. It verifies the
caller's Firebase ID token with the Admin SDK and returns the uid, or raises
``UNAUTHENTICATED`` (docs/02-architecture/security.md#authentication). A valid
token does not make a request honest — routes still validate their inputs — but
no route runs without one.

Local dev/test may set ``AUTH_DISABLED=true`` to attribute every request to
``DEV_UID`` and skip token verification. That escape hatch refuses to engage
when ``ENV=prod`` — a misconfigured prod service fails closed, it does not run
wide open.
"""

from __future__ import annotations

from typing import Annotated

from fastapi import Depends, Request

from app.config import Settings, get_settings
from app.errors import Unauthenticated

_BEARER_PREFIX = "Bearer "


def _bearer_token(request: Request) -> str:
    """Extract the bearer token, or raise ``UNAUTHENTICATED``."""
    header = request.headers.get("Authorization", "")
    if not header.startswith(_BEARER_PREFIX):
        raise Unauthenticated("Missing or malformed Authorization header.")
    token = header[len(_BEARER_PREFIX) :].strip()
    if not token:
        raise Unauthenticated("Empty bearer token.")
    return token


def require_uid(
    request: Request,
    settings: Annotated[Settings, Depends(get_settings)],
) -> str:
    """Resolve the authenticated uid, or raise ``UNAUTHENTICATED``.

    Stashes the uid on ``request.state`` so the logging middleware can attribute
    the request without re-verifying.
    """
    if settings.auth_disabled and settings.env != "prod":
        request.state.uid = settings.dev_uid
        return settings.dev_uid

    token = _bearer_token(request)
    # Lazy import: firebase-admin (and its native crypto deps) is only needed on
    # the real auth path, so the stub/dev service and its tests never load it.
    from app.firebase import admin

    try:
        uid = admin.verify_id_token(token)
    except Unauthenticated:
        raise
    except Exception as exc:  # firebase-admin raises a family of token errors
        raise Unauthenticated("Invalid or expired token.") from exc

    request.state.uid = uid
    return uid


RequireUid = Annotated[str, Depends(require_uid)]
