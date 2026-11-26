"""Call-message store for VIGIL — voice-mail messages saved as text.

The Android app (drive mode) records what a caller says when Vigil answers and
acts as the user's assistant, then POSTs the transcript here. Vigil can later
read it aloud (spell it out) or summarize it via the LLM.
"""

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.database import get_db
from backend.models import CallMessage, User
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/call-messages", tags=["call-messages"])


class CallMessageIn(BaseModel):
    caller: str = "unknown"
    phone: str | None = None
    text: str = ""
    audio_path: str | None = None
    duration_seconds: int = 0


@router.post("")
async def create_call_message(
    body: CallMessageIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    rec = CallMessage(
        user_id=current_user.id,
        caller=body.caller or "unknown",
        phone=body.phone,
        text=body.text or "",
        audio_path=body.audio_path,
        duration_seconds=body.duration_seconds,
    )
    db.add(rec)
    db.commit()
    db.refresh(rec)
    return {"ok": True, "id": rec.id}


@router.get("")
def list_call_messages(
    limit: int = 50,
    unread_only: bool = False,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    q = db.query(CallMessage).filter(CallMessage.user_id == current_user.id)
    if unread_only:
        q = q.filter(CallMessage.read == False)  # noqa: E712
    rows = q.order_by(CallMessage.created_at.desc()).limit(limit).all()
    return [
        {
            "id": r.id,
            "caller": r.caller,
            "phone": r.phone,
            "text": r.text,
            "summary": r.summary,
            "duration_seconds": r.duration_seconds,
            "read": r.read,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        }
        for r in rows
    ]


@router.post("/{call_id}/read")
def mark_read(
    call_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    rec = db.query(CallMessage).filter(
        CallMessage.id == call_id, CallMessage.user_id == current_user.id
    ).first()
    if not rec:
        raise HTTPException(status_code=404, detail="Call message not found")
    rec.read = True
    db.commit()
    return {"ok": True}


@router.post("/{call_id}/summarize")
async def summarize_call(
    call_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from backend.classifier.llm_scorer import LLMScorer
    from backend.config import settings

    rec = db.query(CallMessage).filter(
        CallMessage.id == call_id, CallMessage.user_id == current_user.id
    ).first()
    if not rec:
        raise HTTPException(status_code=404, detail="Call message not found")
    if not rec.text.strip():
        raise HTTPException(status_code=400, detail="No transcript to summarize")

    providers = []
    if settings.gmi_api_key:
        providers.append({
            "key": settings.gmi_api_key, "model": settings.gmi_model, "url": settings.gmi_base_url,
        })
    if settings.groq_api_key:
        providers.append({
            "key": settings.groq_api_key, "model": settings.groq_model, "url": "https://api.groq.com/openai/v1",
        })
    if not providers:
        rec.summary = rec.text[:500]
        db.commit()
        return {"summary": rec.summary}

    scorer = LLMScorer(providers[0]["key"], providers[0]["model"], providers[0]["url"])
    try:
        result = await scorer._score_once(
            text=(
                f"Voice-mail transcript from {rec.caller}:\n{rec.text}\n\n"
                "Summarize this in 2-3 plain sentences: who called, what they wanted, "
                "and any action needed. Reply with the summary text only."
            ),
            sender=rec.caller,
            group_name="call-messages",
            sender_rules=None,
            keyword_matches=None,
        )
        summary = result.get("summary") or rec.text[:500]
    except Exception:
        summary = rec.text[:500]
    rec.summary = summary
    db.commit()
    return {"summary": summary}


@router.post("/summarize-all")
async def summarize_all(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from backend.classifier.llm_scorer import LLMScorer
    from backend.config import settings

    rows = (
        db.query(CallMessage)
        .filter(CallMessage.user_id == current_user.id, CallMessage.text != "")
        .order_by(CallMessage.created_at.desc())
        .limit(20)
        .all()
    )
    if not rows:
        return {"summary": "No call messages yet."}
    transcripts = "\n".join(
        f"- {r.caller}: {r.text[:500]}" for r in reversed(rows)
    )
    providers = []
    if settings.gmi_api_key:
        providers.append({
            "key": settings.gmi_api_key, "model": settings.gmi_model, "url": settings.gmi_base_url,
        })
    if settings.groq_api_key:
        providers.append({
            "key": settings.groq_api_key, "model": settings.groq_model, "url": "https://api.groq.com/openai/v1",
        })
    if not providers:
        return {"summary": transcripts[:1000]}

    scorer = LLMScorer(providers[0]["key"], providers[0]["model"], providers[0]["url"])
    try:
        result = await scorer._score_once(
            text=(
                f"Here are recent voice-mail call messages:\n{transcripts}\n\n"
                "Give a concise digest: who called, the key topics, and any urgent "
                "items needing action. Plain text, max 5 sentences."
            ),
            sender="call-messages",
            group_name="call-messages",
            sender_rules=None,
            keyword_matches=None,
        )
        summary = result.get("summary") or transcripts[:1000]
    except Exception:
        summary = transcripts[:1000]
    return {"summary": summary}