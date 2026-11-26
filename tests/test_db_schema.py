from __future__ import annotations

import re

import pytest
from sqlalchemy import create_engine

from backend.db.schema import (
    apply_schema,
    drop_sql,
    load_schema_sql,
    schema_path,
    table_names,
)
from backend.db.tenant import (
    current_tenant_id,
    normalize_tenant_id,
    require_tenant_id,
    set_tenant_on_session,
    tenant_scope,
)

TENANT_A = "0199a000-0000-7000-8000-000000000001"
TENANT_B = "0199a000-0000-7000-8000-000000000002"


def test_normalize_tenant_id_accepts_uuid_and_canonicalizes() -> None:
    assert normalize_tenant_id(TENANT_A.upper()) == TENANT_A
    with pytest.raises(ValueError):
        normalize_tenant_id("not-a-uuid")
    with pytest.raises(ValueError):
        normalize_tenant_id("")


def test_tenant_scope_is_nested_and_restored() -> None:
    assert current_tenant_id() is None
    with pytest.raises(RuntimeError):
        require_tenant_id()

    with tenant_scope(TENANT_A):
        assert require_tenant_id() == TENANT_A
        with tenant_scope(TENANT_B):
            assert current_tenant_id() == TENANT_B
        assert current_tenant_id() == TENANT_A

    assert current_tenant_id() is None


class FakeSession:
    def __init__(self) -> None:
        self.calls: list[tuple[str, dict]] = []

    def execute(self, statement, params=None):  # type: ignore[no-untyped-def]
        self.calls.append((str(statement), params or {}))


def test_set_tenant_uses_transaction_local_setting() -> None:
    session = FakeSession()
    set_tenant_on_session(session, TENANT_A)  # type: ignore[arg-type]
    assert len(session.calls) == 1
    sql, params = session.calls[0]
    assert "set_config('app.tenant_id'" in sql
    assert ", true)" in sql
    assert params == {"tenant_id": TENANT_A}


def test_schema_file_exists_and_parses() -> None:
    assert schema_path().is_file()
    sql = load_schema_sql()
    tables = table_names(sql)
    assert len(tables) >= 40
    assert len(tables) == len(set(tables))
    assert {"tenants", "users", "messages", "devices", "confirmations", "audit_events"} <= set(tables)


def _scoped_tables(sql: str) -> set[str]:
    block = re.search(r"scoped text\[\] := array\[(.*?)\];", sql, re.S)
    assert block, "RLS scoped array not found"
    return set(re.findall(r"'([a-z_][a-z0-9_]*)'", block.group(1)))


def test_every_tenant_column_is_protected_by_rls() -> None:
    sql = load_schema_sql()
    tables = table_names(sql)
    scoped = _scoped_tables(sql)

    assert scoped <= set(tables), f"RLS names unknown tables: {scoped - set(tables)}"

    unsafe: list[str] = []
    for name in tables:
        block = re.search(
            rf"create\s+table\s+{name}\s*\((.*?)\n\);",
            sql,
            re.S | re.I,
        )
        assert block, f"could not read definition of {name}"
        columns = block.group(1)
        has_tenant = re.search(r"\btenant_id\s+uuid\b", columns) is not None
        if has_tenant and name not in scoped:
            unsafe.append(name)
        if name in scoped and not has_tenant:
            unsafe.append(name)
    assert unsafe == [], f"tables inconsistent with RLS list: {unsafe}"


def test_drop_sql_covers_functions_and_tables() -> None:
    sql = load_schema_sql()
    statements = drop_sql(sql)
    assert "drop function if exists app_current_tenant()" in statements
    for name in table_names(sql):
        assert f"drop table if exists {name} cascade;" in statements
    assert statements.index("drop table if exists call_messages") < statements.index("drop table if exists tenants")


def test_apply_schema_refuses_sqlite() -> None:
    engine = create_engine("sqlite://")
    with engine.connect() as connection:
        with pytest.raises(RuntimeError):
            apply_schema(connection)
