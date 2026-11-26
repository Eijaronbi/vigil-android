"""Clerk-authenticated production identity and tenant routing."""

from __future__ import annotations

from collections.abc import Callable
from typing import Annotated

from fastapi import APIRouter, Depends, Header

from backend.auth.clerk import ClerkPrincipal, ClerkTokenVerifier, get_clerk_verifier
from backend.core.errors import AppError, invalid_token, tenant_forbidden

router = APIRouter(prefix="/api/v2", tags=["production-auth"])


def get_current_principal(
    verifier: Annotated[ClerkTokenVerifier, Depends(get_clerk_verifier)],
    authorization: Annotated[str | None, Header()] = None,
) -> ClerkPrincipal:
    if not authorization:
        raise invalid_token("Sign in with Clerk to continue.")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise invalid_token("Use a Bearer Clerk session token.")
    return verifier.verify(token.strip())


def get_tenant_principal(
    tenant_id: str,
    principal: Annotated[ClerkPrincipal, Depends(get_current_principal)],
) -> ClerkPrincipal:
    if not principal.tenant_id or not principal.role:
        raise AppError(
            "tenant_required",
            "This Clerk session has no Vigil workspace membership.",
            403,
        )
    if tenant_id != principal.tenant_id:
        raise tenant_forbidden()
    return principal


def require_tenant_roles(*roles: str) -> Callable:
    allowed = frozenset(roles)
    if not allowed:
        raise ValueError("At least one tenant role is required")

    def authorize(
        principal: Annotated[ClerkPrincipal, Depends(get_tenant_principal)],
    ) -> ClerkPrincipal:
        if principal.role not in allowed:
            raise AppError(
                "permission_denied",
                "Your workspace role cannot perform this action.",
                403,
            )
        return principal

    return authorize


def _session_body(principal: ClerkPrincipal) -> dict[str, str]:
    return {
        "tenant_id": principal.tenant_id or "",
        "user_id": principal.user_id,
        "role": principal.role or "",
        "session_id": principal.session_id,
    }


@router.get("/auth/me")
def auth_me(principal: Annotated[ClerkPrincipal, Depends(get_current_principal)]) -> dict:
    tenant = None
    if principal.tenant_id and principal.role:
        tenant = {
            "id": principal.tenant_id,
            "slug": principal.tenant_slug,
            "role": principal.role,
        }
    return {
        "auth_provider": principal.auth_provider,
        "user_id": principal.user_id,
        "session_id": principal.session_id,
        "tenant": tenant,
    }


@router.get("/tenants/{tenant_id}/session")
def tenant_session_context(
    principal: Annotated[ClerkPrincipal, Depends(get_tenant_principal)],
) -> dict[str, str]:
    return _session_body(principal)


@router.get("/tenants/{tenant_id}/admin-session")
def tenant_admin_session_context(
    principal: Annotated[
        ClerkPrincipal, Depends(require_tenant_roles("owner", "admin"))
    ],
) -> dict[str, str]:
    return {**_session_body(principal), "authorization": "tenant_admin"}


__all__ = [
    "get_current_principal",
    "get_tenant_principal",
    "require_tenant_roles",
    "router",
]
