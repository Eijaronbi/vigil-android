import json
import time
from collections import defaultdict, deque
from dataclasses import dataclass
from datetime import datetime

from sqlalchemy.orm import Session

from backend.core.errors import AppError
from backend.integrations import approvals, runtime
from backend.integrations.credentials import (
    cipher,
    hint,
    params_hash,
)
from backend.integrations.http import SafeHttpClient
from backend.integrations.models import (
    IntegrationAudit,
    IntegrationConnection,
)
from backend.integrations.registry import Connector, Operation, registry

RATE_LIMIT = 60
RATE_WINDOW_SECONDS = 60
_calls: dict[tuple[int, str], deque] = defaultdict(deque)


@dataclass
class Context:
    connector: Connector
    config: dict
    secrets: dict
    http: SafeHttpClient
    user_id: int
    db: Session


def _client() -> SafeHttpClient:
    return SafeHttpClient(transport=runtime.transport(), resolve_dns=runtime.resolve_dns())


def get_connection(db: Session, user_id: int, connector_id: str) -> IntegrationConnection | None:
    return (
        db.query(IntegrationConnection)
        .filter(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.connector_id == connector_id,
        )
        .first()
    )


def connected_ids(db: Session, user_id: int) -> set[str]:
    rows = (
        db.query(IntegrationConnection.connector_id)
        .filter(
            IntegrationConnection.user_id == user_id,
            IntegrationConnection.status == "active",
        )
        .all()
    )
    return {row[0] for row in rows}


def _config(row: IntegrationConnection) -> dict:
    try:
        value = json.loads(row.config_json or "{}")
    except json.JSONDecodeError as exc:
        raise AppError("config_error", "Stored connector settings are malformed.", 409) from exc
    return value if isinstance(value, dict) else {}


def _context(row: IntegrationConnection, db: Session) -> Context:
    secrets = cipher().decrypt(row.secret_blob) if row.secret_blob else {}
    return Context(
        connector=registry.get(row.connector_id),
        config=_config(row),
        secrets=secrets,
        http=_client(),
        user_id=row.user_id,
        db=db,
    )


def _check_rate_limit(user_id: int, connector_id: str) -> None:
    now = time.monotonic()
    bucket = _calls[(user_id, connector_id)]
    while bucket and now - bucket[0] > RATE_WINDOW_SECONDS:
        bucket.popleft()
    if len(bucket) >= RATE_LIMIT:
        raise AppError("rate_limited", "Too many connector requests. Try again shortly.", 429)
    bucket.append(now)


def _audit(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    operation: str,
    status: str,
    error_code: str | None,
    digest: str,
    duration_ms: int,
) -> None:
    db.add(
        IntegrationAudit(
            user_id=user_id,
            connector_id=connector_id,
            operation=operation,
            status=status,
            error_code=error_code,
            params_hash=digest,
            duration_ms=duration_ms,
        )
    )
    db.commit()


async def _invoke(ctx: Context, operation: Operation, params: dict) -> object:
    return await operation.handler(ctx, params)


def _validate_secrets(connector: Connector, secrets: dict) -> None:
    missing = []
    for key, label in connector.auth_fields.items():
        required = "optional" not in label.lower()
        if required and not str(secrets.get(key, "")).strip():
            missing.append(key)
    if missing:
        raise AppError(
            "validation_failed",
            f"Missing credentials: {', '.join(sorted(set(missing)))}.",
            400,
        )


async def connect(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    config: dict,
    secrets: dict,
) -> IntegrationConnection:
    connector = registry.get(connector_id)
    if not isinstance(config, dict) or not isinstance(secrets, dict):
        raise AppError("validation_failed", "Configuration is malformed.", 400)
    _validate_secrets(connector, secrets)

    ctx = Context(
        connector=connector,
        config=config,
        secrets=secrets,
        http=_client(),
        user_id=user_id,
        db=db,
    )
    health = {"status": "ok", "detail": "Connected."}
    if connector.health is not None:
        try:
            health = await connector.health(ctx)
        except AppError:
            raise
        except Exception as exc:
            raise AppError("provider_unreachable", "The connection test failed.", 502) from exc

    encrypted = cipher().encrypt(secrets)
    row = get_connection(db, user_id, connector_id)
    if row is None:
        row = IntegrationConnection(user_id=user_id, connector_id=connector_id)
        db.add(row)
    row.status = "active"
    row.config_json = json.dumps(config, separators=(",", ":"), sort_keys=True)
    row.secret_blob = encrypted
    row.secret_hint = hint(secrets)
    row.health = str(health.get("status", "ok"))[:20]
    row.health_detail = str(health.get("detail", ""))[:255] or None
    row.last_checked_at = datetime.now()
    db.commit()
    db.refresh(row)
    return row


def disconnect(db: Session, *, user_id: int, connector_id: str) -> bool:
    registry.get(connector_id)
    row = get_connection(db, user_id, connector_id)
    if row is None:
        return False
    db.delete(row)
    db.commit()
    return True


async def test_connection(db: Session, *, user_id: int, connector_id: str) -> dict:
    connector = registry.get(connector_id)
    row = get_connection(db, user_id, connector_id)
    if row is None:
        raise AppError("not_connected", "Connect this service first.", 409)
    _check_rate_limit(user_id, connector_id)
    ctx = _context(row, db)
    if connector.health is None:
        result = {"status": "ok", "detail": "No probe required."}
    else:
        try:
            result = await connector.health(ctx)
        except AppError as exc:
            row.health = "degraded" if exc.status_code >= 500 else exc.code
            row.health_detail = exc.message[:255]
            row.last_checked_at = datetime.now()
            db.commit()
            raise
    row.health = str(result.get("status", "ok"))[:20]
    row.health_detail = str(result.get("detail", ""))[:255] or None
    row.last_checked_at = datetime.now()
    db.commit()
    return {"connected": True, "health": row.health, "detail": row.health_detail}


def request_approval(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    operation_id: str,
    params: dict,
) -> dict:
    connector, operation = registry.operation(connector_id, operation_id)
    cleaned = operation.validate(params)
    digest = params_hash(connector.id, operation.id, cleaned)
    row = get_connection(db, user_id, connector_id)
    if row is None or row.status != "active":
        raise AppError("not_connected", "Connect this service first.", 409)
    token, expires_at = approvals.issue(
        db,
        user_id=user_id,
        connector_id=connector.id,
        operation=operation.id,
        params_hash=digest,
    )
    return {
        "status": "approval_required",
        "connector": connector.id,
        "operation": operation.id,
        "approval_token": token,
        "expires_at": expires_at.isoformat(),
        "summary": operation.summary,
    }


async def execute(
    db: Session,
    *,
    user_id: int,
    connector_id: str,
    operation_id: str,
    params: dict,
    approval_token: str | None = None,
) -> dict:
    connector, operation = registry.operation(connector_id, operation_id)
    cleaned = operation.validate(params)
    row = get_connection(db, user_id, connector_id)
    if row is None or row.status != "active":
        raise AppError("not_connected", "Connect this service first.", 409)
    _check_rate_limit(user_id, connector_id)

    digest = params_hash(connector.id, operation.id, cleaned)
    if operation.requires_approval:
        approvals.consume(
            db,
            user_id=user_id,
            connector_id=connector.id,
            operation=operation.id,
            params_hash=digest,
            token=approval_token or "",
        )

    ctx = _context(row, db)
    started = time.monotonic()
    try:
        result = await _invoke(ctx, operation, cleaned)
    except AppError as exc:
        _audit(
            db,
            user_id=user_id,
            connector_id=connector.id,
            operation=operation.id,
            status="error",
            error_code=exc.code,
            digest=digest,
            duration_ms=int((time.monotonic() - started) * 1000),
        )
        raise
    except Exception as exc:
        _audit(
            db,
            user_id=user_id,
            connector_id=connector.id,
            operation=operation.id,
            status="error",
            error_code="provider_error",
            digest=digest,
            duration_ms=int((time.monotonic() - started) * 1000),
        )
        raise AppError("provider_error", "The connector failed unexpectedly.", 502) from exc

    _audit(
        db,
        user_id=user_id,
        connector_id=connector.id,
        operation=operation.id,
        status="ok",
        error_code=None,
        digest=digest,
        duration_ms=int((time.monotonic() - started) * 1000),
    )
    return {
        "ok": True,
        "connector": connector.id,
        "operation": operation.id,
        "data": result,
    }
