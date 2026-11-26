import asyncio
import hashlib
import hmac
import json
import time as time_module

import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import User, Webhook, WebhookLog
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/webhooks", tags=["webhooks"])


class RegisterWebhookRequest(BaseModel):
    name: str
    url: str
    secret: str = ""
    events: str = "*"
    retry_count: int = 3


class UpdateWebhookRequest(BaseModel):
    name: str | None = None
    url: str | None = None
    secret: str | None = None
    events: str | None = None
    enabled: bool | None = None
    retry_count: int | None = None


@router.post("/register")
def register_webhook(
    body: RegisterWebhookRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = Webhook(
        user_id=current_user.id,
        name=body.name,
        url=body.url,
        secret=body.secret,
        events=body.events,
        retry_count=max(1, min(body.retry_count, 10)),
    )
    db.add(wh)
    db.commit()
    db.refresh(wh)
    return {"id": wh.id, "name": wh.name, "url": wh.url, "events": wh.events, "enabled": wh.enabled}


@router.get("")
def list_webhooks(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    hooks = db.query(Webhook).filter(Webhook.user_id == current_user.id).order_by(Webhook.created_at.desc()).all()
    return {
        "webhooks": [
            {
                "id": h.id,
                "name": h.name,
                "url": h.url,
                "events": h.events,
                "enabled": h.enabled,
                "retry_count": h.retry_count,
                "created_at": h.created_at.isoformat(),
            }
            for h in hooks
        ]
    }


@router.get("/{webhook_id}")
def get_webhook(
    webhook_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = db.query(Webhook).filter(Webhook.id == webhook_id, Webhook.user_id == current_user.id).first()
    if not wh:
        raise HTTPException(status_code=404, detail="Webhook not found")
    return {
        "id": wh.id,
        "name": wh.name,
        "url": wh.url,
        "events": wh.events,
        "enabled": wh.enabled,
        "retry_count": wh.retry_count,
        "created_at": wh.created_at.isoformat(),
    }


@router.put("/{webhook_id}")
def update_webhook(
    webhook_id: int,
    body: UpdateWebhookRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = db.query(Webhook).filter(Webhook.id == webhook_id, Webhook.user_id == current_user.id).first()
    if not wh:
        raise HTTPException(status_code=404, detail="Webhook not found")
    if body.name is not None:
        wh.name = body.name
    if body.url is not None:
        wh.url = body.url
    if body.secret is not None:
        wh.secret = body.secret
    if body.events is not None:
        wh.events = body.events
    if body.enabled is not None:
        wh.enabled = body.enabled
    if body.retry_count is not None:
        wh.retry_count = max(1, min(body.retry_count, 10))
    db.commit()
    return {"ok": True}


@router.delete("/{webhook_id}")
def delete_webhook(
    webhook_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = db.query(Webhook).filter(Webhook.id == webhook_id, Webhook.user_id == current_user.id).first()
    if not wh:
        raise HTTPException(status_code=404, detail="Webhook not found")
    db.delete(wh)
    db.commit()
    return {"ok": True}


@router.post("/{webhook_id}/test")
async def test_webhook(
    webhook_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = db.query(Webhook).filter(Webhook.id == webhook_id, Webhook.user_id == current_user.id).first()
    if not wh:
        raise HTTPException(status_code=404, detail="Webhook not found")
    payload = {
        "event": "test",
        "source": "vigil",
        "text": "This is a test payload from Vigil",
        "sender": "System",
        "importance": 5,
        "timestamp": time_module.time(),
    }
    status_code, response_text, duration = await _deliver(wh.url, wh.secret, payload, 1)
    log_entry = WebhookLog(webhook_id=wh.id, event="test", status="delivered" if status_code and status_code < 500 else "failed", status_code=status_code, response=str(response_text)[:500], duration_ms=duration)
    db.add(log_entry)
    db.commit()
    return {
        "ok": status_code is not None and status_code < 500,
        "status_code": status_code,
        "response": str(response_text)[:500] if response_text else None,
        "duration_ms": duration,
    }


@router.get("/{webhook_id}/logs")
def webhook_logs(
    webhook_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    wh = db.query(Webhook).filter(Webhook.id == webhook_id, Webhook.user_id == current_user.id).first()
    if not wh:
        raise HTTPException(status_code=404, detail="Webhook not found")
    logs = db.query(WebhookLog).filter(WebhookLog.webhook_id == wh.id).order_by(WebhookLog.created_at.desc()).limit(50).all()
    return {
        "logs": [
            {
                "id": entry.id,
                "event": entry.event,
                "status": entry.status,
                "status_code": entry.status_code,
                "response": entry.response,
                "duration_ms": entry.duration_ms,
                "created_at": entry.created_at.isoformat(),
            }
            for entry in logs
        ]
    }


async def _deliver(url: str, secret: str | None, payload: dict, retries: int) -> tuple[int | None, str | None, int]:
    body = json.dumps(payload, separators=(",", ":")).encode()
    headers = {"Content-Type": "application/json", "User-Agent": "Vigil-Webhook/1.0"}
    if secret:
        sig = hmac.new(secret.encode(), body, hashlib.sha256).hexdigest()
        headers["X-Vigil-Signature"] = f"sha256={sig}"
    for attempt in range(retries):
        t0 = time_module.monotonic()
        try:
            async with httpx.AsyncClient(timeout=15) as client:
                resp = await client.post(url, content=body, headers=headers)
            duration = int((time_module.monotonic() - t0) * 1000)
            return resp.status_code, resp.text[:1000], duration
        except Exception as e:
            duration = int((time_module.monotonic() - t0) * 1000)
            if attempt < retries - 1:
                await asyncio.sleep(2 ** attempt)
            else:
                return None, str(e), duration
    return None, "max retries exceeded", 0


async def dispatch_to_webhooks(
    db: Session,
    event: str,
    source: str,
    text: str,
    sender: str = "Unknown",
    importance: int = 5,
    group: str = "",
    message_id: int | None = None,
    user_id: int | None = None,
):
    if user_id is None:
        raise ValueError("user_id is required for tenant-scoped webhook dispatch")
    hooks = db.query(Webhook).filter(
        Webhook.user_id == user_id,
        Webhook.enabled.is_(True),
    ).all()
    for wh in hooks:
        if wh.events != "*" and event not in wh.events.split(","):
            continue
        payload = {
            "event": event,
            "source": source,
            "text": text,
            "sender": sender,
            "importance": importance,
            "group": group,
            "message_id": message_id,
            "timestamp": time_module.time(),
        }
        status_code, response_text, duration = await _deliver(wh.url, wh.secret, payload, wh.retry_count)
        log_entry = WebhookLog(
            webhook_id=wh.id,
            event=event,
            status="delivered" if status_code and status_code < 500 else "failed",
            status_code=status_code,
            response=str(response_text)[:500] if response_text else None,
            duration_ms=duration,
        )
        db.add(log_entry)
    db.commit()
