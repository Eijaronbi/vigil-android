import logging
from collections.abc import Generator

from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session, sessionmaker

from backend.config import settings
from backend.models import Base, User

IS_POSTGRES = settings.database_url.startswith("postgresql")
APP_SCHEMA = "app"


def _build_engine():
    if IS_POSTGRES:
        return create_engine(
            settings.database_url,
            pool_pre_ping=True,
            pool_size=settings.database_pool_size,
            max_overflow=settings.database_max_overflow,
            pool_recycle=settings.database_pool_recycle,
            pool_timeout=settings.database_pool_timeout,
            connect_args={"options": f"-c search_path={APP_SCHEMA}"},
            future=True,
        )
    return create_engine(settings.database_url, connect_args={"check_same_thread": False})


engine = _build_engine()
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def get_db() -> Generator[Session, None, None]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def init_db() -> None:
    """Create the application-facing schema.

    Postgres deployments keep the canonical multi-tenant schema in ``public``
    (production/schema.sql, RLS enabled) and serve the legacy API layer from a
    dedicated ``app`` schema so both can coexist in one database.

    Initialization is serialized with a Postgres advisory lock so that several
    API workers booting at the same time cannot race on DDL.
    """
    if IS_POSTGRES:
        with engine.begin() as connection:
            connection.execute(text("select pg_advisory_xact_lock(80123451)"))
            connection.execute(text(f"create schema if not exists {APP_SCHEMA}"))
            Base.metadata.create_all(bind=connection)
            _create_app_indexes(connection)
    else:
        Base.metadata.create_all(bind=engine)
    _migrate_schema()


def _create_app_indexes(connection) -> None:
    """Hot-path indexes for the app-facing schema."""
    statements = [
        "create index if not exists ix_app_messages_group_ts "
        "on app.messages (group_id, timestamp desc)",
        "create index if not exists ix_app_messages_ts on app.messages (timestamp desc)",
        "create index if not exists ix_app_groups_user on app.groups (user_id)",
        "create index if not exists ix_app_monitor_targets_user on app.monitor_targets (user_id)",
        "create index if not exists ix_app_rules_group on app.rules (group_id)",
        "create index if not exists ix_app_call_messages_user on app.call_messages (user_id)",
        "create index if not exists ix_app_expected_messages_user "
        "on app.expected_messages (user_id)",
    ]
    for statement in statements:
        connection.execute(text(statement))


def _migrate_schema() -> None:
    users_table = f"{APP_SCHEMA}.users" if IS_POSTGRES else "users"
    db = SessionLocal()
    try:
        inspector = __import__("sqlalchemy").inspect(engine)
        columns = [
            c["name"]
            for c in inspector.get_columns(
                "users", schema=APP_SCHEMA if IS_POSTGRES else None
            )
        ]

        add_column = (
            "ALTER TABLE {table} ADD COLUMN IF NOT EXISTS {ddl}"
            if IS_POSTGRES
            else "ALTER TABLE {table} ADD COLUMN {ddl}"
        )

        if "password_hash" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="password_hash VARCHAR(255)")))
        if "google_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="google_id VARCHAR(255)")))
        if "github_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="github_id VARCHAR(255)")))
        if "clerk_user_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="clerk_user_id VARCHAR(255)")))
        if "avatar_url" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="avatar_url VARCHAR(1024)")))
        if "telegram_bot_token" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="telegram_bot_token VARCHAR(255)")))
        if "telegram_chat_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="telegram_chat_id VARCHAR(255)")))
        if "whatsapp_access_token" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="whatsapp_access_token VARCHAR(512)")))
        if "whatsapp_phone_number_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="whatsapp_phone_number_id VARCHAR(255)")))
        if "whatsapp_verify_token" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="whatsapp_verify_token VARCHAR(255)")))
        if "whatsapp_app_secret" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="whatsapp_app_secret VARCHAR(512)")))
        if "gmail_access_token" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_access_token VARCHAR(2048)")))
        if "gmail_refresh_token" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_refresh_token VARCHAR(512)")))
        if "gmail_token_expiry" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_token_expiry DATETIME")))
        if "gmail_user_email" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_user_email VARCHAR(255)")))
        if "gmail_oauth_client_id" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_oauth_client_id VARCHAR(512)")))
        if "gmail_oauth_client_secret" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="gmail_oauth_client_secret VARCHAR(512)")))
        if "wallet_address" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="wallet_address VARCHAR(255)")))
        if "auth_method" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="auth_method VARCHAR(20) NOT NULL DEFAULT 'password'")))
        if "email_verified" not in columns:
            db.execute(text(add_column.format(table=users_table, ddl="email_verified BOOLEAN NOT NULL DEFAULT 0")))

        if "email" in columns:
            db.execute(text(f"CREATE INDEX IF NOT EXISTS ix_users_email ON {users_table}(email)"))
        if "google_id" in columns:
            db.execute(text(f"CREATE INDEX IF NOT EXISTS ix_users_google_id ON {users_table}(google_id)"))
        if "github_id" in columns:
            db.execute(text(f"CREATE INDEX IF NOT EXISTS ix_users_github_id ON {users_table}(github_id)"))
        if "clerk_user_id" in columns:
            db.execute(text(f"CREATE INDEX IF NOT EXISTS ix_users_clerk_user_id ON {users_table}(clerk_user_id)"))
        if "wallet_address" in columns:
            db.execute(text(f"CREATE INDEX IF NOT EXISTS ix_users_wallet_address ON {users_table}(wallet_address)"))

        existing = db.query(User).filter(User.id == 1).first()
        if existing and not existing.password_hash and not existing.google_id and not existing.wallet_address:
            existing.auth_method = "password"
            from backend.config import settings as cfg
            import bcrypt
            existing.password_hash = bcrypt.hashpw(
                cfg.auth_password.encode(), bcrypt.gensalt()
            ).decode()
            db.commit()

        db.commit()
    except Exception:
        db.rollback()
        logging.getLogger("vigil.database").exception("schema migration failed")
    finally:
        db.close()
