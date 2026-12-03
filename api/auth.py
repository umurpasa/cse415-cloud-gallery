"""Validation of Microsoft Entra ID access tokens and of Lambda callbacks."""
import hashlib
import hmac
import os

import jwt

TENANT_ID = os.environ.get("ENTRA_TENANT_ID", "")
API_CLIENT_ID = os.environ.get("ENTRA_API_CLIENT_ID", "")
REQUIRED_SCOPE = "access_as_user"

_jwks = jwt.PyJWKClient(
    f"https://login.microsoftonline.com/{TENANT_ID}/discovery/v2.0/keys",
    cache_keys=True,
)


class AuthError(Exception):
    pass


def validate_bearer(auth_header: str | None) -> dict:
    """Return the token claims if the header carries a valid access token."""
    if not auth_header or not auth_header.startswith("Bearer "):
        raise AuthError("missing bearer token")
    token = auth_header.split(" ", 1)[1]
    try:
        signing_key = _jwks.get_signing_key_from_jwt(token)
        claims = jwt.decode(
            token,
            signing_key.key,
            algorithms=["RS256"],
            audience=API_CLIENT_ID,
            issuer=f"https://login.microsoftonline.com/{TENANT_ID}/v2.0",
            options={"require": ["exp", "iat", "aud", "iss", "oid"]},
        )
    except jwt.PyJWTError as exc:
        raise AuthError(f"invalid token: {exc}") from exc
    if REQUIRED_SCOPE not in claims.get("scp", "").split():
        raise AuthError("missing scope")
    return claims


def verify_signature(body: bytes, signature: str | None, secret: bytes) -> bool:
    if not signature:
        return False
    expected = hmac.new(secret, body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, signature)
