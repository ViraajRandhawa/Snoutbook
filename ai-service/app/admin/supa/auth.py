"""Supabase Auth access tokens, checked against the project's JWKS (asymmetric
signing keys): signature, expiry, audience and issuer. The uid is ``sub``."""

from __future__ import annotations

from functools import lru_cache
from typing import Any


@lru_cache(maxsize=4)
def _jwks(url: str) -> Any:  # noqa: ANN401 — jwt.PyJWKClient
    import jwt

    return jwt.PyJWKClient(f"{url.rstrip('/')}/auth/v1/.well-known/jwks.json", lifespan=3600)


def verify(token: str, supabase_url: str) -> str:
    """The signed-in user's uid; raises on any token that is not one."""
    import jwt

    key = _jwks(supabase_url).get_signing_key_from_jwt(token)
    claims = jwt.decode(
        token,
        key.key,
        algorithms=["ES256", "RS256"],
        audience="authenticated",
        issuer=f"{supabase_url.rstrip('/')}/auth/v1",
        options={"require": ["exp", "sub", "aud", "iss"]},
    )
    # A guest is an anonymous user with role "authenticated", as a Firebase guest's
    # token passes verify_id_token; "anon" is the bare publishable key, nobody.
    if claims.get("role") != "authenticated":
        raise jwt.InvalidTokenError("not a signed-in user")
    return str(claims["sub"])
