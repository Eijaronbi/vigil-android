import json

from fastapi import APIRouter, Depends
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from backend.core.errors import AppError
from backend.database import get_db
from backend.integrations import catalog  # noqa: F401
from backend.integrations import executor
from backend.integrations.credentials import redact
from backend.integrations.models import IntegrationAudit
from backend.integrations.registry import registry
from backend.routers.auth import User, get_current_user

router = APIRouter(prefix="/api/integrations", tags=["integrations"])


class ConnectRequest(BaseModel):
    config: dict = Field(default_factory=dict)
    secrets: dict = Field(default_factory=dict)


class ExecuteRequest(BaseModel):
    operation: str
    params: dict = Field(default_factory=dict)
    approval_token: str | None = None


class ApprovalRequest(BaseModel):
    operation: str
    params: dict = Field(default_factory=dict)


def _row_config(row) -> dict:
    try:
        value = json.loads(row.config_json or "{}")
    except json.JSONDecodeError:
        return {}
    return value if isinstance(value, dict) else {}


def _summary(db: Session, user_id: int, connector) -> dict:
    row = executor.get_connection(db, user_id, connector.id)
    operations = [
        {
            "id": operation.id,
            "summary": operation.summary,
            "write": operation.write,
            "requires_approval": operation.requires_approval,
            "params": operation.params,
            "required": list(operation.required),
        }
        for operation in connector.operations.values()
    ]
    return {
        "id": connector.id,
        "name": connector.name,
        "description": connector.description,
        "category": connector.category,
        "docs_url": connector.docs_url,
        "connected": bool(row and row.status == "active"),
        "status": row.status if row else "not_connected",
        "health": row.health if row else "unknown",
        "health_detail": row.health_detail if row else None,
        "secret_hint": row.secret_hint if row else None,
        "config": _row_config(row) if row else {},
        "auth_fields": list(connector.auth_fields.keys()),
        "config_fields": connector.config_fields,
        "operations": operations,
        "supports_events": connector.supports_events,
    }


@router.get("")
def list_integrations(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return {
        "connectors": [
            _summary(db, current_user.id, connector) for connector in registry.all()
        ]
    }


@router.get("/{connector_id}")
def get_integration(
    connector_id: str,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return _summary(db, current_user.id, registry.get(connector_id))


@router.post("/{connector_id}/connect")
async def connect_integration(
    connector_id: str,
    body: ConnectRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    row = await executor.connect(
        db,
        user_id=current_user.id,
        connector_id=connector_id,
        config=body.config,
        secrets=body.secrets,
    )
    return {
        "connected": True,
        "connector": connector_id,
        "status": row.status,
        "health": row.health,
        "detail": row.health_detail,
        "secret_hint": row.secret_hint,
        "secrets": {key: redact(str(value)) for key, value in body.secrets.items()},
    }


@router.post("/{connector_id}/test")
async def test_integration(
    connector_id: str,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return await executor.test_connection(
        db, user_id=current_user.id, connector_id=connector_id
    )


@router.post("/{connector_id}/disconnect")
def disconnect_integration(
    connector_id: str,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    removed = executor.disconnect(db, user_id=current_user.id, connector_id=connector_id)
    return {"connected": False, "connector": connector_id, "removed": removed}


@router.get("/{connector_id}/operations")
def list_operations(
    connector_id: str,
    current_user: User = Depends(get_current_user),
):
    connector = registry.get(connector_id)
    return {
        "connector": connector.id,
        "operations": [
            {
                "id": operation.id,
                "summary": operation.summary,
                "write": operation.write,
                "requires_approval": operation.requires_approval,
                "params": operation.params,
                "required": list(operation.required),
            }
            for operation in connector.operations.values()
        ],
    }


@router.post("/{connector_id}/approvals")
def request_approval(
    connector_id: str,
    body: ApprovalRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return executor.request_approval(
        db,
        user_id=current_user.id,
        connector_id=connector_id,
        operation_id=body.operation,
        params=body.params,
    )


@router.post("/{connector_id}/execute")
async def execute_operation(
    connector_id: str,
    body: ExecuteRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    connector = registry.get(connector_id)
    operation = connector.operations.get(body.operation)
    if operation is None:
        raise AppError("not_found", "Unknown operation for this connector.", 404)
    if operation.requires_approval and not body.approval_token:
        pending = executor.request_approval(
            db,
            user_id=current_user.id,
            connector_id=connector_id,
            operation_id=body.operation,
            params=body.params,
        )
        return JSONResponse(status_code=202, content=pending)
    return await executor.execute(
        db,
        user_id=current_user.id,
        connector_id=connector_id,
        operation_id=body.operation,
        params=body.params,
        approval_token=body.approval_token,
    )


@router.get("/{connector_id}/audit")
def get_audit(
    connector_id: str,
    limit: int = 20,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    registry.get(connector_id)
    limit = max(1, min(limit, 100))
    rows = (
        db.query(IntegrationAudit)
        .filter(
            IntegrationAudit.user_id == current_user.id,
            IntegrationAudit.connector_id == connector_id,
        )
        .order_by(IntegrationAudit.created_at.desc())
        .limit(limit)
        .all()
    )
    return {
        "audit": [
            {
                "operation": row.operation,
                "status": row.status,
                "error_code": row.error_code,
                "duration_ms": row.duration_ms,
                "at": row.created_at.isoformat(),
            }
            for row in rows
        ]
    }
