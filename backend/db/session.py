"""Engine and tenant-scoped session factory for the Postgres schema."""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager
from functools import lru_cache

from sqlalchemy import Engine, create_engine
from sqlalchemy.orm import Session, sessionmaker

from backend.config import Settings, settings
from backend.db.tenant import set_tenant_on_session, tenant_scope


def is_postgres(url: str) -> bool:
    return url.startswith("postgresql")


def create_engine_for(s: Settings | None = None) -> Engine:
    active = s or settings
    if not is_postgres(active.database_url):
        raise RuntimeError(
            "The production data layer requires Postgres. "
            "Set DATABASE_URL to a postgresql+psycopg:// URL."
        )
    return create_engine(
        active.database_url,
        pool_pre_ping=True,
        pool_size=active.database_pool_size,
        max_overflow=active.database_max_overflow,
        future=True,
    )


@lru_cache(maxsize=1)
def get_engine() -> Engine:
    return create_engine_for(settings)


@lru_cache(maxsize=1)
def get_session_factory() -> sessionmaker[Session]:
    return sessionmaker(bind=get_engine(), autoflush=False, expire_on_commit=False)


def reset_engine_cache() -> None:
    """Test helper: forget the cached engine and factory."""
    get_session_factory.cache_clear()
    get_engine.cache_clear()


@contextmanager
def tenant_session(tenant_id: str, factory: sessionmaker[Session] | None = None) -> Iterator[Session]:
    """Open a transaction, bind the tenant, yield the session, commit or roll back.

    Callers must not commit or roll back inside the block; let this context manager
    own the transaction so the tenant setting and the writes share one boundary.
    """
    maker = factory or get_session_factory()
    session = maker()
    try:
        with session.begin():
            set_tenant_on_session(session, tenant_id)
            with tenant_scope(tenant_id):
                yield session
    finally:
        session.close()


__all__ = [
    "create_engine_for",
    "get_engine",
    "get_session_factory",
    "is_postgres",
    "reset_engine_cache",
    "tenant_session",
]
