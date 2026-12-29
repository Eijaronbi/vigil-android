"""Row level security for user owned tables.

The API already filters every query by the signed in user. RLS is the second
wall: when it is on, Postgres itself refuses to hand back a row that belongs
to somebody else, even if a query forgets the filter.

The request identity travels in two session settings:

    app.current_user_id   the signed in user id
    app.current_user_role admin when the token carries the admin role

Policies read those settings, so the database decides what a request may see.
Without Postgres, or with RLS turned off, these helpers do nothing and the
API filters remain the only gate.
"""

from __future__ import annotations

import logging
from typing import Any

from sqlalchemy import text
from sqlalchemy.engine import Engine

from backend.config import settings

log = logging.getLogger("vigil.rls")

# table name -> the expression that owns the row
OWNED_TABLES: dict[str, str] = {
    "groups": "user_id",
    "monitor_targets": "user_id",
    "expected_messages": "user_id",
    "webhooks": "user_id",
    "daily_reports": "user_id",
    "call_messages": "user_id",
    "rules": "group_id IN (SELECT id FROM groups WHERE user_id = vigil_uid())",
    "messages": "group_id IN (SELECT id FROM groups WHERE user_id = vigil_uid())",
    "digest_queue": "message_id IN (SELECT id FROM messages WHERE group_id IN (SELECT id FROM groups WHERE user_id = vigil_uid()))",
    "webhook_logs": "webhook_id IN (SELECT id FROM webhooks WHERE user_id = vigil_uid())",
}

ADMIN_ROLE = "admin"


def _is_postgres(engine: Engine | Any) -> bool:
    try:
        return engine.dialect.name == "postgresql"
    except Exception:
        return False


def apply_request_identity(db: Any, token_data: dict) -> None:
    """Tell the database who is asking, so the policies can decide."""
    if db is None or not token_data:
        return
    bind = getattr(db, "bind", None)
    if bind is None or not _is_postgres(bind):
        return
    user_id = token_data.get("user_id")
    role = token_data.get("role") or "user"
    try:
        db.execute(
            text("SELECT set_config('app.current_user_id', :uid, true)"),
            {"uid": str(user_id)},
        )
        db.execute(
            text("SELECT set_config('app.current_user_role', :role, true)"),
            {"role": role},
        )
    except Exception:
        log.warning("could not set the request identity for row level security")


def enable_rls(engine: Engine) -> bool:
    """Turn on row level security and install the ownership policies."""
    if not settings.enable_rls:
        return False
    if not _is_postgres(engine):
        log.warning("row level security needs Postgres; the API filters stay the only gate")
        return False

    statements = [
        """
        CREATE OR REPLACE FUNCTION vigil_uid() RETURNS integer AS $$
            SELECT NULLIF(current_setting('app.current_user_id', true), '')::integer
        $$ LANGUAGE sql STABLE
        """,
        """
        CREATE OR REPLACE FUNCTION vigil_is_admin() RETURNS boolean AS $$
            SELECT current_setting('app.current_user_role', true) = 'admin'
        $$ LANGUAGE sql STABLE
        """,
    ]

    with engine.begin() as conn:
        conn.execute(text("SELECT 1"))
        for statement in statements:
            conn.execute(text(statement))
        for table, owner in OWNED_TABLES.items():
            conn.execute(text(f"ALTER TABLE {table} ENABLE ROW LEVEL SECURITY"))
            conn.execute(text(f"ALTER TABLE {table} FORCE ROW LEVEL SECURITY"))
            policy = f"{table}_owner_policy"
            conn.execute(text(f"DROP POLICY IF EXISTS {policy} ON {table}"))
            conn.execute(
                text(
                    f"CREATE POLICY {policy} ON {table} "
                    f"USING ({owner} = vigil_uid() OR vigil_is_admin()) "
                    f"WITH CHECK ({owner} = vigil_uid() OR vigil_is_admin())"
                )
            )
    log.info("row level security enabled on %s tables", len(OWNED_TABLES))
    return True


def rls_status(engine: Engine) -> dict:
    """What the database currently enforces."""
    if not _is_postgres(engine):
        return {"enabled": False, "dialect": "sqlite", "tables": []}
    enabled: list[str] = []
    with engine.connect() as conn:
        for table in OWNED_TABLES:
            row = conn.execute(
                text("SELECT relrowsecurity FROM pg_class WHERE relname = :t"),
                {"t": table},
            ).fetchone()
            if row and row[0]:
                enabled.append(table)
    return {
        "enabled": bool(enabled),
        "dialect": "postgresql",
        "tables": sorted(enabled),
        "requested": settings.enable_rls,
    }
