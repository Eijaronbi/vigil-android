
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import ExpectedMessage, User
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/expected", tags=["expected"])


class ExpectedMessageCreate(BaseModel):
    platform: str
    contact: str
    keywords: str = ""
    note: str = ""


class ExpectedMessageUpdate(BaseModel):
    platform: str | None = None
    contact: str | None = None
    keywords: str | None = None
    note: str | None = None
    enabled: bool | None = None


@router.post("")
def create_expected(
    body: ExpectedMessageCreate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    em = ExpectedMessage(
        user_id=current_user.id,
        platform=body.platform.lower(),
        contact=body.contact,
        keywords=body.keywords,
        note=body.note,
    )
    db.add(em)
    db.commit()
    db.refresh(em)
    return {
        "id": em.id,
        "platform": em.platform,
        "contact": em.contact,
        "keywords": em.keywords,
        "note": em.note,
        "enabled": em.enabled,
    }


@router.get("")
def list_expected(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    items = (
        db.query(ExpectedMessage)
        .filter(ExpectedMessage.user_id == current_user.id)
        .order_by(ExpectedMessage.created_at.desc())
        .all()
    )
    return {
        "expected": [
            {
                "id": e.id,
                "platform": e.platform,
                "contact": e.contact,
                "keywords": e.keywords,
                "note": e.note,
                "enabled": e.enabled,
                "created_at": e.created_at.isoformat(),
            }
            for e in items
        ]
    }


@router.put("/{expected_id}")
def update_expected(
    expected_id: int,
    body: ExpectedMessageUpdate,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    em = db.query(ExpectedMessage).filter(ExpectedMessage.id == expected_id, ExpectedMessage.user_id == current_user.id).first()
    if not em:
        raise HTTPException(status_code=404, detail="Expected message not found")
    if body.platform is not None:
        em.platform = body.platform.lower()
    if body.contact is not None:
        em.contact = body.contact
    if body.keywords is not None:
        em.keywords = body.keywords
    if body.note is not None:
        em.note = body.note
    if body.enabled is not None:
        em.enabled = body.enabled
    db.commit()
    return {"ok": True}


@router.delete("/{expected_id}")
def delete_expected(
    expected_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    em = db.query(ExpectedMessage).filter(ExpectedMessage.id == expected_id, ExpectedMessage.user_id == current_user.id).first()
    if not em:
        raise HTTPException(status_code=404, detail="Expected message not found")
    db.delete(em)
    db.commit()
    return {"ok": True}


def check_expected_messages(
    db: Session,
    user_id: int,
    platform: str,
    sender: str,
    text: str,
) -> list[ExpectedMessage]:
    items = (
        db.query(ExpectedMessage)
        .filter(
            ExpectedMessage.user_id == user_id,
            ExpectedMessage.enabled.is_(True),
            ExpectedMessage.platform == platform.lower(),
        )
        .all()
    )
    matches = []
    for em in items:
        contact_lower = em.contact.lower()
        if contact_lower in sender.lower() or contact_lower in text.lower():
            matches.append(em)
            continue
        if em.keywords:
            for kw in em.keywords.split(","):
                if kw.strip().lower() in text.lower():
                    matches.append(em)
                    break
    return matches
