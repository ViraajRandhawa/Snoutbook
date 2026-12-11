"""Revoke the Sign in with Apple tokens of an account being deleted (Duet H11).

App Store guideline 5.1.1(v): deleting an account made with Sign in with Apple
must also revoke its Apple tokens. On Supabase the app gets a fresh
authorization code from Apple just before deleting, sends it here, then calls
``delete_my_account``. This route trades the code for a refresh token at Apple
and revokes it. Apple accepts that only from the app's own developer key (a
.p8 with "Sign in with Apple" enabled), so the key never goes near the phone.

Best effort: any failure answers ``revoked: false`` with a short reason and the
app deletes the account anyway. The code is never logged.
Contract: docs/02-architecture/api-spec.md.
"""

from __future__ import annotations

import logging
import time
from pathlib import Path
from typing import Annotated, Any

import httpx
from fastapi import APIRouter, Depends

from app.api.schemas import AppleRevokeRequest, AppleRevokeResponse
from app.deps import AuthedUid, SettingsDep

logger = logging.getLogger("pawid")
router = APIRouter(tags=["account"])

APPLE = "https://appleid.apple.com"
SECRET_SECONDS = 300  # a client secret lives for one call; Apple allows up to six months


class AppleRevoker:
    """Talks to Apple's token endpoints with a client secret signed by our key."""

    def __init__(
        self,
        key_pem: str,
        key_id: str,
        team_id: str,
        client_id: str,
        transport: httpx.BaseTransport | None = None,
    ) -> None:
        self._key = key_pem
        self._key_id = key_id
        self._team_id = team_id
        self._client_id = client_id
        self._transport = transport

    def client_secret(self) -> str:
        import jwt

        now = int(time.time())
        return jwt.encode(
            {
                "iss": self._team_id,
                "iat": now,
                "exp": now + SECRET_SECONDS,
                "aud": APPLE,
                "sub": self._client_id,
            },
            self._key,
            algorithm="ES256",
            headers={"kid": self._key_id},
        )

    def revoke(self, code: str) -> tuple[bool, str]:
        auth = {"client_id": self._client_id, "client_secret": self.client_secret()}
        with httpx.Client(base_url=APPLE, timeout=10, transport=self._transport) as http:
            r = http.post(
                "/auth/token", data={**auth, "code": code, "grant_type": "authorization_code"}
            )
            if r.status_code != 200:
                return False, f"apple refused the code ({_error(r)})"
            body = r.json()
            token, hint = body.get("refresh_token"), "refresh_token"
            if not token:
                token, hint = body.get("access_token"), "access_token"
            if not token:
                return False, "apple sent no token"
            r = http.post("/auth/revoke", data={**auth, "token": token, "token_type_hint": hint})
            if r.status_code != 200:
                return False, f"apple refused the revoke ({_error(r)})"
        return True, "revoked"


def _error(r: httpx.Response) -> str:
    try:
        return str(r.json().get("error") or r.status_code)
    except ValueError:
        return str(r.status_code)


def get_apple_revoker(settings: SettingsDep) -> AppleRevoker | None:
    s = settings
    if not (s.apple_signin_key_file and s.apple_signin_key_id and s.apple_signin_team_id):
        return None
    try:
        key = Path(s.apple_signin_key_file).read_text(encoding="utf-8")
    except OSError:
        return None
    return AppleRevoker(
        key,
        s.apple_signin_key_id,
        s.apple_signin_team_id,
        s.apple_client_id,
    )


@router.post(
    "/account/apple-revoke", response_model=AppleRevokeResponse, response_model_by_alias=True
)
def apple_revoke(
    body: AppleRevokeRequest,
    uid: AuthedUid,
    revoker: Annotated[AppleRevoker | None, Depends(get_apple_revoker)],
) -> Any:  # noqa: ANN401
    if revoker is None:
        logger.warning("apple revoke not configured", extra={"uid": uid})
        return AppleRevokeResponse(revoked=False, reason="not configured")
    try:
        ok, reason = revoker.revoke(body.authorization_code)
    except (httpx.HTTPError, ValueError) as exc:
        ok, reason = False, f"apple unreachable ({type(exc).__name__})"
    logger.info("apple revoke", extra={"uid": uid, "revoked": ok, "reason": reason})
    return AppleRevokeResponse(revoked=ok, reason=reason)
