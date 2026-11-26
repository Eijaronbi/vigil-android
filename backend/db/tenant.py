"""Tenant context.

Two rules from ``docs/production/02-DATA-MODEL.md``:

1. Every tenant-scoped query runs inside a transaction with ``app.tenant_id`` set.
2. If it is not set, RLS returns zero rows and rejects inserts. We fail closed.

The context variable is for logging and assertions; the database setting is what
enforces isolation.
"""

from __future__ import annotations

import uuid
from contextlib import contextmanager
from contextvars import ContextVar, Token
from typing import Iterator

from sqlalchemy import text
from sqlalchemy.orm import Session

_current_tenant: ContextVar[str | None] = ContextVar("vigil_tenant_id", default=None)


def normalize_tenant_id(tenant_id: str) -> str:
    """Validate and canonicalize a tenant UUID. Raises ``ValueError``."""
    try:
        return str(uuid.UUID(str(tenant_id)))
    except (ValueError, AttributeError, TypeError) as exc:
        raise ValueError("tenant_id must be a UUID") from exc


def current_tenant_id() -> str | None:
    return _current_tenant.get()


def require_tenant_id() -> str:
    tenant_id = _current_tenant.get()
    if not tenant_id:
        raise RuntimeError("No tenant context is active.")
    return tenant_id


@contextmanager
def tenant_scope(tenant_id: str) -> Iterator[str]:
    """Bind the tenant for the duration of a block (logging, assertions)."""
    canonical = normalize_tenant_id(tenant_id)
    token: Token[str | None] = _current_tenant.set(canonical)
    try:
        yield canonical
    finally:
        _current_tenant.reset(token)


def set_tenant_on_session(session: Session, tenant_id: str) -> str:
    """Set ``app.tenant_id`` for the current transaction only.

    Must be called after a transaction has started. ``set_config(..., true)`` is
    transaction-local, so a pooled connection cannot leak one tenant into the next
    request.
    """
    canonical = normalize_tenant_id(tenant_id)
    session.execute(
        text("select set_config('app.tenant_id', :tenant_id, true)"),
        {"tenant_id": canonical},
    )
    return canonical


__all__ = [
    "current_tenant_id",
    "normalize_tenant_id",
    "require_tenant_id",
    "set_tenant_on_session",
    "tenant_scope",
]
