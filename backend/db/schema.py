"""Load and apply the canonical ``production/schema.sql``.

The SQL file is the canonical first migration (README: change control). Alembic
revision ``0001_initial`` calls :func:`apply_schema`; development bootstrap can call
it directly. It is intentionally not split on semicolons: PostgreSQL ``DO`` blocks and
functions contain them.
"""

from __future__ import annotations

import os
import re
from pathlib import Path

from sqlalchemy import Connection

_REPO_ROOT = Path(__file__).resolve().parents[2]
_SCHEMA_CANDIDATES = (
    _REPO_ROOT / "production" / "schema.sql",
    # Compatibility with the historical checkout layout. The repository's
    # canonical location above always wins when both files exist.
    _REPO_ROOT / "docs" / "production" / "schema.sql",
    _REPO_ROOT.parent / "docs" / "production" / "schema.sql",
)
DEFAULT_SCHEMA_PATH = _SCHEMA_CANDIDATES[0]

_CREATE_TABLE_RE = re.compile(
    r"^\s*create\s+table\s+(?:if\s+not\s+exists\s+)?([a-z_][a-z0-9_]*)",
    re.IGNORECASE | re.MULTILINE,
)
_IDENTIFIER_RE = re.compile(r"^[a-z_][a-z0-9_]*$")


def schema_path() -> Path:
    override = os.environ.get("VIGIL_SCHEMA_SQL")
    if override:
        return Path(override)
    for candidate in _SCHEMA_CANDIDATES:
        if candidate.is_file():
            return candidate
    return DEFAULT_SCHEMA_PATH


def load_schema_sql(path: Path | None = None) -> str:
    target = path or schema_path()
    if not target.is_file():
        raise FileNotFoundError(f"schema.sql not found at {target}")
    sql = target.read_text(encoding="utf-8").strip()
    if not sql:
        raise ValueError(f"schema.sql at {target} is empty")
    return sql


def table_names(sql: str | None = None) -> list[str]:
    """Return table names in creation order."""
    text = sql if sql is not None else load_schema_sql()
    return _CREATE_TABLE_RE.findall(text)


def drop_sql(sql: str | None = None) -> str:
    names = table_names(sql)
    statements = [
        "drop function if exists app_current_tenant() cascade;",
        "drop function if exists reject_mutation() cascade;",
    ]
    for name in reversed(names):
        if not _IDENTIFIER_RE.match(name):
            raise ValueError(f"refusing to drop suspicious identifier: {name!r}")
        statements.append(f"drop table if exists {name} cascade;")
    return "\n".join(statements) + "\n"


def apply_schema(connection: Connection, sql: str | None = None) -> None:
    """Execute the schema on a Postgres connection.

    Multi-statement execution goes through the DBAPI cursor because SQLAlchemy's
    extended protocol rejects multiple commands in one statement.
    """
    if connection.dialect.name != "postgresql":
        raise RuntimeError("schema.sql targets PostgreSQL 16")
    raw = load_schema_sql() if sql is None else sql
    with connection.connection.driver_connection.cursor() as cursor:
        cursor.execute(raw)


def drop_schema(connection: Connection, sql: str | None = None) -> None:
    if connection.dialect.name != "postgresql":
        raise RuntimeError("schema.sql targets PostgreSQL 16")
    statements = drop_sql(sql)
    with connection.connection.driver_connection.cursor() as cursor:
        cursor.execute(statements)


__all__ = [
    "DEFAULT_SCHEMA_PATH",
    "apply_schema",
    "drop_schema",
    "drop_sql",
    "load_schema_sql",
    "schema_path",
    "table_names",
]
