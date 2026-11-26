"""Create the production schema in an empty Postgres database.

Usage:
    python -m backend.scripts.init_db
    python -m backend.scripts.init_db --drop   # destructive, dev only

Refuses to run against SQLite. Requires DATABASE_URL to point at Postgres.
"""

from __future__ import annotations

import argparse
import sys

from sqlalchemy import create_engine

from backend.config import settings
from backend.db.schema import apply_schema, drop_schema, load_schema_sql
from backend.db.session import is_postgres


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Apply schema.sql")
    parser.add_argument("--drop", action="store_true", help="drop tables first (dev only)")
    args = parser.parse_args(argv)

    if not is_postgres(settings.database_url):
        print("Refusing: DATABASE_URL is not Postgres.", file=sys.stderr)
        return 2

    engine = create_engine(settings.database_url, future=True)
    with engine.begin() as connection:
        if args.drop:
            drop_schema(connection)
        apply_schema(connection, load_schema_sql())
    print("Schema applied.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
