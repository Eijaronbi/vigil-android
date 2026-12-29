"""The admin space.

Only a token with the admin role may pass the gate on these routes. The
surface is read heavy on purpose: it shows what the system holds and how hard
it is working, without handing out anybody else's secrets.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends
from sqlalchemy import func
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import (
    CallMessage,
    ExpectedMessage,
    Group,
    Message,
    MonitorTarget,
    Rule,
    User,
    Webhook,
)
from backend.llm_pool import llm_pool
from backend.routers.auth import require_admin

router = APIRouter(prefix="/api/admin", tags=["admin"])


@router.get("/overview")
def overview(
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Counts across the whole system for the admin."""
    return {
        "users": db.query(func.count(User.id)).scalar() or 0,
        "free_users": db.query(func.count(User.id))
        .filter(User.auth_method == "free")
        .scalar()
        or 0,
        "clerk_users": db.query(func.count(User.id))
        .filter(User.auth_method == "clerk")
        .scalar()
        or 0,
        "admin_users": db.query(func.count(User.id))
        .filter(User.auth_method == "admin")
        .scalar()
        or 0,
        "groups": db.query(func.count(Group.id)).scalar() or 0,
        "messages": db.query(func.count(Message.id)).scalar() or 0,
        "rules": db.query(func.count(Rule.id)).scalar() or 0,
        "targets": db.query(func.count(MonitorTarget.id)).scalar() or 0,
        "expected_messages": db.query(func.count(ExpectedMessage.id)).scalar() or 0,
        "webhooks": db.query(func.count(Webhook.id)).scalar() or 0,
        "call_messages": db.query(func.count(CallMessage.id)).scalar() or 0,
        "model_pool": llm_pool.state(),
    }


@router.get("/users")
def list_users(
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Every account, without the secrets that belong to them."""
    rows = (
        db.query(User)
        .order_by(User.id)
        .all()
    )
    out = []
    for user in rows:
        out.append(
            {
                "id": user.id,
                "name": user.name,
                "email": user.email,
                "auth_method": user.auth_method,
                "email_verified": user.email_verified,
                "created_at": user.created_at.isoformat() if user.created_at else None,
                "groups": db.query(func.count(Group.id))
                .filter(Group.user_id == user.id)
                .scalar()
                or 0,
                "messages": db.query(func.count(Message.id))
                .join(Group)
                .filter(Group.user_id == user.id)
                .scalar()
                or 0,
            }
        )
    return {"users": out, "count": len(out)}
