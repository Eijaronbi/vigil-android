"""Verify Clerk session tokens and map their organization claims to Vigil tenancy.

Clerk owns login, sessions and organization membership. Vigil never accepts a
client-supplied tenant independently of the signed organization claims in the
Clerk token. Legacy ``/api/auth`` routes remain compatibility-only; ``/api/v2``
uses this verifier.
"""

from __future__ import annotations

import base64
from dataclasses import dataclass, field
from functools import lru_cache

import jwt

from backend.config import Settings, settings
from backend.core.errors import AppError, invalid_token, token_expired

ROLE_BY_CLERK_ORG_ROLE = {
    "org:owner": "owner",
    "org:admin": "admin",
    "org:member": "member",
    "org:viewer": "viewer",
}


@dataclass(frozen=True)
class ClerkPrincipal:
    user_id: str
    session_id: str
    tenant_id: str | None
    tenant_slug: str | None
    role: str | None
    auth_provider: str = "clerk"
    claims: dict = field(default_factory=dict)


def _decode_frontend_api(publishable_key: str) -> str:
    """Return the Clerk Frontend API hostname embedded in a publishable key."""
    if not publishable_key.startswith(("pk_test_", "pk_live_")):
        raise ValueError("Clerk publishable key has an unsupported format")
    encoded = publishable_key.removeprefix("pk_test_").removeprefix("pk_live_")
    try:
        decoded = base64.b64decode(encoded + "=" * (-len(encoded) % 4), validate=True)
        host = decoded.decode("ascii").rstrip("$").strip()
    except (ValueError, UnicodeDecodeError) as exc:
        raise ValueError("Clerk publishable key is malformed") from exc
    if not host or any(char in host for char in "/?#@ "):
        raise ValueError("Clerk publishable key does not contain a valid hostname")
    return host


def clerk_urls(active: Settings) -> tuple[str, str]:
    """Resolve ``(issuer, JWKS URL)`` without contacting Clerk."""
    host = _decode_frontend_api(active.clerk_publishable_key) if active.clerk_publishable_key else ""
    issuer = active.clerk_issuer or (f"https://{host}" if host else "")
    jwks_url = active.clerk_jwks_url or (f"{issuer}/.well-known/jwks.json" if issuer else "")
    if not issuer or not jwks_url:
        raise ValueError("Set CLERK_PUBLISHABLE_KEY or both CLERK_ISSUER and CLERK_JWKS_URL")
    return issuer, jwks_url


class ClerkTokenVerifier:
    """Verify a Clerk RS256 session token against Clerk's rotating JWKS."""

    def __init__(
        self,
        *,
        issuer: str,
        jwks_url: str,
        authorized_parties: frozenset[str] = frozenset(),
    ) -> None:
        if not issuer.startswith("https://") or not jwks_url.startswith("https://"):
            raise ValueError("Clerk issuer and JWKS URL must use HTTPS")
        self._issuer = issuer
        self._authorized_parties = authorized_parties
        self._jwks = jwt.PyJWKClient(jwks_url, cache_keys=True, timeout=5, lifespan=300)

    def verify(self, token: str) -> ClerkPrincipal:
        if not token:
            raise invalid_token()
        try:
            key = self._jwks.get_signing_key_from_jwt(token).key
        except jwt.PyJWKClientError as exc:
            # Unknown kids are bad tokens. Transport/DNS failures mean the auth
            # provider could not be checked and must not be disguised as a bad login.
            if "Unable to find a signing key" in str(exc):
                raise invalid_token() from exc
            raise AppError(
                "auth_provider_unavailable",
                "Clerk token verification is temporarily unavailable.",
                503,
                headers={"Retry-After": "5"},
            ) from exc
        except jwt.InvalidTokenError as exc:
            raise invalid_token() from exc

        try:
            claims = jwt.decode(
                token,
                key,
                algorithms=["RS256"],
                issuer=self._issuer,
                options={
                    "require": ["exp", "iat", "sub", "sid", "iss"],
                    "verify_aud": False,
                },
            )
        except jwt.ExpiredSignatureError as exc:
            raise token_expired() from exc
        except jwt.InvalidTokenError as exc:
            raise invalid_token() from exc

        if self._authorized_parties and claims.get("azp") not in self._authorized_parties:
            raise invalid_token("This session was issued for a different application.")

        user_id = claims.get("sub")
        session_id = claims.get("sid")
        if not isinstance(user_id, str) or not user_id or not isinstance(session_id, str) or not session_id:
            raise invalid_token()

        tenant_id = claims.get("org_id")
        tenant_slug = claims.get("org_slug")
        org_role = claims.get("org_role")
        if tenant_id is None and tenant_slug is None and org_role is None:
            return ClerkPrincipal(
                user_id, session_id, None, None, None, claims=claims
            )
        if not isinstance(tenant_id, str) or not tenant_id or not isinstance(org_role, str):
            raise AppError("tenant_required", "Select a Vigil workspace and sign in again.", 403)
        role = ROLE_BY_CLERK_ORG_ROLE.get(org_role)
        if role is None:
            raise AppError("permission_denied", "Your Clerk organization role is not supported.", 403)
        if tenant_slug is not None and not isinstance(tenant_slug, str):
            raise invalid_token()
        return ClerkPrincipal(
            user_id, session_id, tenant_id, tenant_slug, role, claims=claims
        )


@lru_cache(maxsize=1)
def get_clerk_verifier() -> ClerkTokenVerifier:
    try:
        issuer, jwks_url = clerk_urls(settings)
        parties = frozenset(
            party.strip() for party in settings.clerk_authorized_parties.split(",") if party.strip()
        )
        return ClerkTokenVerifier(
            issuer=issuer,
            jwks_url=jwks_url,
            authorized_parties=parties,
        )
    except ValueError as exc:
        raise AppError(
            "auth_not_configured",
            "Clerk authentication is not configured for Vigil.",
            503,
        ) from exc


def reset_clerk_verifier_cache() -> None:
    """Test/configuration helper: forget cached verifier and cached JWKS client."""
    get_clerk_verifier.cache_clear()


__all__ = [
    "ROLE_BY_CLERK_ORG_ROLE",
    "ClerkPrincipal",
    "ClerkTokenVerifier",
    "clerk_urls",
    "get_clerk_verifier",
    "reset_clerk_verifier_cache",
]
