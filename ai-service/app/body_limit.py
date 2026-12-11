"""Request-body cap, enforced while the body arrives (Duet H16).

FastAPI parses a multipart form (spooling files past 1 MB to /tmp) and
``request.body()`` reads everything before a route can look at the size, so a
route's own length check comes too late: a body of any size had already been
taken in. This middleware refuses a declared ``Content-Length`` over the cap at
once, and counts the bytes of a body sent without one: past the cap the app is
told the client went away (it stops reading). Either way the caller gets the
400 ``INVALID_IMAGE`` / ``too_large`` envelope the upload routes already send
for an oversized photo, so every app build reads it as before.
"""

from __future__ import annotations

import json
from collections.abc import Callable

from starlette.types import ASGIApp, Message, Receive, Scope, Send

_BODY = json.dumps(
    {
        "error": {
            "code": "INVALID_IMAGE",
            "message": "That photo is too large.",
            "detail": {"reason": "too_large"},
        }
    }
).encode()


async def _too_large(send: Send) -> None:
    await send(
        {
            "type": "http.response.start",
            "status": 400,
            "headers": [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(_BODY)).encode()),
                (b"connection", b"close"),
            ],
        }
    )
    await send({"type": "http.response.body", "body": _BODY})


class BodyLimit:
    """Cap each request's body at ``limit_for(path)`` bytes."""

    def __init__(self, app: ASGIApp, limit_for: Callable[[str], int]) -> None:
        self.app = app
        self.limit_for = limit_for

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        limit = self.limit_for(scope["path"])
        declared = dict(scope["headers"]).get(b"content-length", b"")
        if declared.isdigit() and int(declared) > limit:
            await _too_large(send)
            return

        seen = 0
        over = started = False

        async def capped() -> Message:
            nonlocal seen, over
            if over:
                return {"type": "http.disconnect"}
            message = await receive()
            if message["type"] == "http.request":
                seen += len(message.get("body", b""))
                if seen > limit:
                    over = True
                    return {"type": "http.disconnect"}
            return message

        async def guarded(message: Message) -> None:
            nonlocal started
            if over and not started:
                return  # the app's answer to the "disconnect"; ours goes instead
            started = started or message["type"] == "http.response.start"
            await send(message)

        try:
            await self.app(scope, capped, guarded)
        except Exception:
            if not over:
                raise
        if over and not started:
            await _too_large(send)
