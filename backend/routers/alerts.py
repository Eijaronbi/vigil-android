
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import ExpectedMessage, MonitorTarget
from backend.routers.auth import get_current_user

router = APIRouter(
    prefix="/api/alerts", tags=["alerts"], dependencies=[Depends(get_current_user)]
)


class AlertCreate(BaseModel):
    kind: str  # "public" (MonitorTarget) | "watch" (ExpectedMessage)
    source: str
    target: str
    label: str = ""
    keywords: str = ""
    repeat: int = 0


class AlertUpdate(BaseModel):
    enabled: bool | None = None
    label: str | None = None


def _to_dict(kind: str, obj) -> dict:
    if kind == "public":
        return {
            "id": obj.id,
            "kind": "public",
            "source": obj.source,
            "target": obj.target_id,
            "label": obj.label,
            "enabled": obj.enabled,
            "repeat": 0,
            "created_at": obj.created_at.isoformat(),
            "last_checked": obj.last_checked.isoformat() if obj.last_checked else None,
        }
    return {
        "id": obj.id,
        "kind": "watch",
        "source": obj.platform,
        "target": obj.contact,
        "label": obj.note or obj.contact,
        "keywords": obj.keywords,
        "enabled": obj.enabled,
        "repeat": 0,
        "created_at": obj.created_at.isoformat(),
    }


@router.get("")
def list_alerts(
    db: Session = Depends(get_db),
    current_user=Depends(get_current_user),
):
    alerts = []
    for t in (
        db.query(MonitorTarget)
        .filter(MonitorTarget.user_id == current_user.id)
        .order_by(MonitorTarget.created_at.desc())
        .all()
    ):
        alerts.append(_to_dict("public", t))
    for e in (
        db.query(ExpectedMessage)
        .filter(ExpectedMessage.user_id == current_user.id)
        .order_by(ExpectedMessage.created_at.desc())
        .all()
    ):
        alerts.append(_to_dict("watch", e))
    alerts.sort(key=lambda a: a["created_at"], reverse=True)
    return {"alerts": alerts}


@router.post("")
def create_alert(
    body: AlertCreate,
    db: Session = Depends(get_db),
    current_user=Depends(get_current_user),
):
    if body.kind not in ("public", "watch"):
        raise HTTPException(status_code=400, detail="kind must be 'public' or 'watch'")
    if body.kind == "public":
        source = body.source.lower()
        if source not in ("telegram", "facebook", "twitter", "x", "whatsapp", "discord", "instagram", "slack", "rss"):
            raise HTTPException(status_code=400, detail="Invalid source")
        clean_source = "twitter" if source == "x" else source
        clean_id = body.target.strip()
        for domain in ("https://x.com/", "https://twitter.com/", "https://facebook.com/",
                       "https://www.facebook.com/", "https://instagram.com/",
                       "https://www.instagram.com/"):
            clean_id = clean_id.replace(domain, "")
        clean_id = clean_id.split("?")[0].split("/")[0]
        if not clean_id:
            raise HTTPException(status_code=400, detail="Invalid target")
        existing = db.query(MonitorTarget).filter(
            MonitorTarget.user_id == current_user.id,
            MonitorTarget.source == clean_source,
            MonitorTarget.target_id == clean_id,
        ).first()
        if existing:
            raise HTTPException(status_code=409, detail="Target already exists")
        t = MonitorTarget(
            user_id=current_user.id,
            source=clean_source,
            target_type="profile",
            target_id=clean_id,
            label=body.label or clean_id,
        )
        db.add(t)
        db.commit()
        db.refresh(t)
        return _to_dict("public", t)
    em = ExpectedMessage(
        user_id=current_user.id,
        platform=body.source.lower(),
        contact=body.target,
        keywords=body.keywords,
        note=body.label,
    )
    db.add(em)
    db.commit()
    db.refresh(em)
    return _to_dict("watch", em)


@router.put("/{alert_id}")
def update_alert(
    alert_id: int,
    body: AlertUpdate,
    db: Session = Depends(get_db),
    current_user=Depends(get_current_user),
):
    t = db.query(MonitorTarget).filter(
        MonitorTarget.id == alert_id,
        MonitorTarget.user_id == current_user.id,
    ).first()
    if t:
        if body.enabled is not None:
            t.enabled = body.enabled
        if body.label is not None:
            t.label = body.label
        db.commit()
        return _to_dict("public", t)
    em = db.query(ExpectedMessage).filter(
        ExpectedMessage.id == alert_id,
        ExpectedMessage.user_id == current_user.id,
    ).first()
    if em:
        if body.enabled is not None:
            em.enabled = body.enabled
        if body.label is not None:
            em.note = body.label
        db.commit()
        return _to_dict("watch", em)
    raise HTTPException(status_code=404, detail="Alert not found")


@router.delete("/{alert_id}")
def delete_alert(
    alert_id: int,
    db: Session = Depends(get_db),
    current_user=Depends(get_current_user),
):
    t = db.query(MonitorTarget).filter(
        MonitorTarget.id == alert_id,
        MonitorTarget.user_id == current_user.id,
    ).first()
    if t:
        db.delete(t)
        db.commit()
        return {"ok": True}
    em = db.query(ExpectedMessage).filter(
        ExpectedMessage.id == alert_id,
        ExpectedMessage.user_id == current_user.id,
    ).first()
    if em:
        db.delete(em)
        db.commit()
        return {"ok": True}
    raise HTTPException(status_code=404, detail="Alert not found")
