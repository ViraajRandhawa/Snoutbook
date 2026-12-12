"""The first thing every request meets (Duet H16, security review C1).

FastAPI parses a multipart form (spooling files past 1 MB to /tmp) and
``request.body()`` reads everything before a route can look at the size or the
caller, so a route's own checks come too late: a body of any size, from anyone,
sent as slowly as they liked, had already been taken in. Before the app reads a
byte, this middleware:

- answers 401 to a request without a ``Bearer`` token when auth is on (the
  token itself is still verified by the route; this only spares the read);
- refuses a declared ``Content-Length`` over the route's cap;
- counts the bytes of a body sent without one and stops at the cap;
- gives the whole body ``deadline`` seconds to arrive.

A refused body is ended by telling the app the client went away (it stops
reading), then answering ourselves. Too large is the 400 ``INVALID_IMAGE`` /
``too_large`` envelope the upload routes already send for an oversized photo,
so every app build reads it as before; too slow is 408.
"""

from __future__ import annotations

import asyncio
import json
import time
import uuid
from collections.abc import Callable
from typing import Any

from starlette.types import ASGIApp, Message, Receive, Scope, Send


def _envelope(code: str, message: str, detail: dict[str, Any] | None = None) -> bytes:
    error: dict[str, Any] = {"code": code, "message": message}
    if detail is not None:
        error["detail"] = detail
    return json.dumps({"error": error}).encode()


TOO_LARGE = (
    400,
    _envelope("INVALID_IMAGE", "That photo is too large.", {"reason": "too_large"}),
)
TOO_SLOW = (408, _envelope("TIMEOUT", "The upload took too long. Please try again."))
NO_TOKEN = (401, _envelope("UNAUTHENTICATED", "Sign-in required."))


async def _answer(send: Send, answer: tuple[int, bytes], request_id: str) -> None:
    status, body = answer
    await send(
        {
            "type": "http.response.start",
            "status": status,
            "headers": [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(body)).encode()),
                (b"connection", b"close"),
                (b"x-request-id", request_id.encode()),
            ],
        }
    )
    await send({"type": "http.response.body", "body": body})


class BodyLimit:
    """Cap each request's body at ``limit_for(path)`` bytes and ``deadline`` s."""

    def __init__(
        self,
        app: ASGIApp,
        limit_for: Callable[[str], int],
        deadline: float = 60.0,
        require_bearer: bool = False,
        open_paths: frozenset[str] = frozenset(),
    ) -> None:
        self.app = app
        self.limit_for = limit_for
        self.deadline = deadline
        self.require_bearer = require_bearer
        self.open_paths = open_paths

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        # The request id starts here, so our own 401/400/408 carry it like every
        # other reply; the request-id middleware reuses it. Refusals are not
        # logged: a flood of them must not become a flood of SD-card writes.
        rid = uuid.uuid4().hex
        scope.setdefault("state", {})["request_id"] = rid
        path = scope["path"]
        headers = dict(scope["headers"])
        if (
            self.require_bearer
            and path not in self.open_paths
            and not headers.get(b"authorization", b"").startswith(b"Bearer ")
        ):
            await _answer(send, NO_TOKEN, rid)
            return
        limit = self.limit_for(path)
        declared = headers.get(b"content-length", b"")
        if declared.isdigit() and int(declared) > limit:
            await _answer(send, TOO_LARGE, rid)
            return

        ends = time.monotonic() + self.deadline
        seen = 0
        refused: tuple[int, bytes] | None = None
        started = complete = False

        async def capped() -> Message:
            nonlocal seen, refused, complete
            if refused is not None:
                return {"type": "http.disconnect"}
            if complete:  # later reads only wait for a disconnect: no deadline
                return await receive()
            try:
                message = await asyncio.wait_for(receive(), max(0.0, ends - time.monotonic()))
            except TimeoutError:
                refused = TOO_SLOW
                return {"type": "http.disconnect"}
            if message["type"] == "http.request":
                seen += len(message.get("body", b""))
                if seen > limit:
                    refused = TOO_LARGE
                    return {"type": "http.disconnect"}
                complete = not message.get("more_body", False)
            return message

        async def guarded(message: Message) -> None:
            nonlocal started
            if refused is not None and not started:
                return  # the app's answer to the "disconnect"; ours goes instead
            started = started or message["type"] == "http.response.start"
            await send(message)

        try:
            await self.app(scope, capped, guarded)
        except Exception:
            if refused is None:
                raise
        if refused is not None and not started:
            await _answer(send, refused, rid)
