from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import User
from backend.routers.auth import get_current_user

router = APIRouter(tags=["dashboard"])

HERE = Path(__file__).resolve().parent.parent.parent

STATIC_FILES = {
    "/styles.css": "text/css",
    "/script.js": "application/javascript",
}


@router.get("/")
def serve_index():
    return FileResponse(HERE / "index.html")


@router.get("/index.html")
def serve_index_direct():
    return FileResponse(HERE / "index.html")


@router.get("/live-demo.html")
def serve_live_demo():
    return FileResponse(HERE / "live-demo.html")


@router.get("/dashboard")
@router.get("/dashboard.html")
def serve_dashboard():
    return FileResponse(HERE / "backend" / "templates" / "dashboard.html")


@router.get("/styles.css")
def serve_css():
    return FileResponse(HERE / "styles.css", media_type="text/css")


@router.get("/script.js")
def serve_js():
    return FileResponse(HERE / "script.js", media_type="application/javascript")


@router.get("/extension/{filename}")
def serve_extension_file(filename: str):
    safe = Path(filename).name
    target = HERE / "extension" / safe
    if not target.is_file():
        raise HTTPException(status_code=404, detail="Not found")
    return FileResponse(target)


@router.get("/downloads/{filename}")
def serve_download(filename: str):
    safe = Path(filename).name
    target = HERE / "downloads" / safe
    if not target.is_file():
        raise HTTPException(status_code=404, detail="Not found")
    return FileResponse(target, filename=safe)


@router.get("/api/dashboard/stats")
def dashboard_stats(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from datetime import datetime, timedelta

    from backend.models import Group, Message

    messages = db.query(Message).join(Group).filter(Group.user_id == current_user.id)
    total = messages.count()
    latest = messages.order_by(Message.timestamp.desc()).first()

    hour_ago = datetime.utcnow() - timedelta(hours=1)
    last_hour = messages.filter(Message.timestamp >= hour_ago)
    messages_last_hour = last_hour.count()
    high_last_hour = last_hour.filter(Message.importance_score >= 7).count()

    groups = db.query(Group).filter(Group.user_id == current_user.id).all()
    source_groups: dict[str, int] = {}
    for group in groups:
        if group.source:
            source_groups[group.source] = source_groups.get(group.source, 0) + 1

    linked_sources = set(source_groups)
    if current_user.telegram_bot_token:
        linked_sources.add("telegram")
    if current_user.whatsapp_access_token:
        linked_sources.add("whatsapp")
    if current_user.gmail_access_token:
        linked_sources.add("gmail")

    live_sources = sorted({
        row[0]
        for row in last_hour.with_entities(Message.source).distinct().all()
        if row[0]
    })

    from backend.models import ExpectedMessage, MonitorTarget

    targets = db.query(MonitorTarget).filter(
        MonitorTarget.user_id == current_user.id
    ).all()
    expected = db.query(ExpectedMessage).filter(
        ExpectedMessage.user_id == current_user.id
    ).all()

    return {
        "total_messages": total,
        "latest_timestamp": latest.timestamp.isoformat() if latest else None,
        "messages_last_hour": messages_last_hour,
        "high_importance_last_hour": high_last_hour,
        "sources": sorted(linked_sources),
        "sources_total": len(linked_sources),
        "sources_live": len(linked_sources),
        "live_sources": live_sources,
        "source_groups": source_groups,
        "groups_total": len(groups),
        "monitors_total": len(targets),
        "monitors_enabled": len([t for t in targets if t.enabled]),
        "expected_messages_total": len(expected),
        "expected_messages_enabled": len([e for e in expected if e.enabled]),
    }


@router.get("/api/dashboard/brief")
def dashboard_brief(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from datetime import datetime, timedelta
    from backend.models import Message, Group

    today = datetime.utcnow().replace(hour=0, minute=0, second=0, microsecond=0)
    yesterday = today - timedelta(days=1)

    messages = db.query(Message).join(Group).filter(Group.user_id == current_user.id)
    total = messages.count()
    today_count = messages.filter(Message.timestamp >= today).count()
    yesterday_count = messages.filter(
        Message.timestamp >= yesterday, Message.timestamp < today
    ).count()

    groups = db.query(Group).filter(Group.user_id == current_user.id).all()
    sources = {}
    for g in groups:
        sources[g.source] = sources.get(g.source, 0) + 1

    priority_groups = [g for g in groups if g.is_priority]

    latest_msgs = (
        messages.order_by(Message.timestamp.desc()).limit(3).all()
    )

    return {
        "total_messages": total,
        "today": today_count,
        "yesterday": yesterday_count,
        "sources": sources,
        "group_count": len(groups),
        "priority_group_count": len(priority_groups),
        "latest": [
            {
                "source": m.source,
                "sender": m.sender,
                "text": m.text[:80] if m.text else "",
                "score": getattr(m, "importance_score", None),
            }
            for m in latest_msgs
        ],
    }
