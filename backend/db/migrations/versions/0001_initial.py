"""Initial production schema.

Revision ID: 0001_initial
Revises: None
Create Date: 2026-10-21

Applies ``production/schema.sql`` (tables, indexes, functions, RLS policies,
append-only triggers, plan seeds). Later changes are separate revisions.
"""
from __future__ import annotations

from alembic import op

from backend.db.schema import apply_schema, drop_sql, load_schema_sql

revision = "0001_initial"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    sql = load_schema_sql()
    if op.get_context().as_sql:
        op.execute(sql)
    else:
        apply_schema(op.get_bind(), sql)


def downgrade() -> None:
    statements = drop_sql()
    if op.get_context().as_sql:
        op.execute(statements)
    else:
        with op.get_bind().connection.driver_connection.cursor() as cursor:
            cursor.execute(statements)
