"""Agent servers the user brings to Vigil.

Vigil does not host coding agents. The user connects an agent server they
already run (opencode, an ACP server for Claude Code or Codex, or an
OpenAI-compatible gateway). Vigil then:

  * lists and syncs the sessions on that server,
  * sends prompts that came from the user's voice,
  * reads the agent's answer back and summarises it for speech.
"""
from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from backend.integrations import executor as integration_executor
from backend.integrations.registry import registry
from backend.models import User
from backend.routers.auth import get_current_user
from backend.routers.chat import _call_llm
from backend.database import get_db

router = APIRouter(prefix="/api/agents", tags=["agents"])

log = logging.getLogger("vigil.agents")

AGENT_CONNECTOR_IDS = ("agent_opencode", "agent_acp", "agent_openai", "claude", "codex")


class ConnectServerRequest(BaseModel):
    connector_id: str = "agent_opencode"
    base_url: str = ""
    auth_style: str = "none"
    auth_header: str = ""
    token: str = ""
    model: str = ""
    workspace: str = ""
    allow_private_network: bool = False


class PromptRequest(BaseModel):
    text: str = ""
    session_id: str = ""
    agent: str = ""
    model: str = ""


class AskRequest(BaseModel):
    text: str = ""
    connector_id: str = ""
    session_id: str = ""


def _connector_ids() -> list[str]:
    return [cid for cid in AGENT_CONNECTOR_IDS if registry.get(cid) is not None]


def _bool(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() in ("true", "1", "yes", "on")


async def _run(
    db,
    user_id: int,
    connector_id: str,
    operation_id: str,
    params: dict | None = None,
) -> Any:
    envelope = await integration_executor.execute(
        db,
        user_id=user_id,
        connector_id=connector_id,
        operation_id=operation_id,
        params=params or {},
    )
    if isinstance(envelope, dict) and "data" in envelope:
        return envelope["data"]
    return envelope


async def _summarise(text: str, *, question: str = "") -> str:
    """Turn an agent answer into something worth saying out loud."""
    if not text.strip():
        return ""
    try:
        response = await _call_llm([
            {
                "role": "system",
                "content": (
                    "You summarise a coding agent's answer for a voice assistant. "
                    "Reply with plain speech, at most three sentences, no markdown, "
                    "no code fences. If the user asked a question, answer it first."
                ),
            },
            {
                "role": "user",
                "content": (
                    f"User asked: {question or 'what happened'}\n\n"
                    f"Agent said:\n{text[:6000]}"
                ),
            },
        ])
    except Exception as exc:  # noqa: BLE001
        log.warning("agent summary failed: %s", exc)
        return text[:600]
    if not isinstance(response, dict) or response.get("error"):
        return text[:600]
    try:
        content = response["choices"][0]["message"].get("content") or ""
    except Exception:
        return text[:600]
    return content.strip() or text[:600]


def _last_reply(messages: Any) -> str:
    if isinstance(messages, dict):
        messages = messages.get("messages") or []
    if not isinstance(messages, list):
        return ""
    for item in reversed(messages):
        if not isinstance(item, dict):
            continue
        text = str(item.get("text") or item.get("reply") or "").strip()
        role = str(item.get("role") or "assistant")
        if text and role in ("assistant", "agent"):
            return text
    return ""


@router.get("")
async def list_agent_servers(
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    connected = integration_executor.connected_ids(db, current_user.id)
    servers = []
    for cid in _connector_ids():
        connector = registry.get(cid)
        servers.append({
            "connector_id": cid,
            "name": connector.name,
            "description": connector.description,
            "category": connector.category,
            "docs_url": connector.docs_url,
            "connected": cid in connected,
            "config_fields": sorted(connector.config_fields.keys()),
            "auth_fields": sorted(connector.auth_fields.keys()),
            "operations": sorted(connector.operations.keys()),
        })
    return {
        "servers": servers,
        "hosting": "bring-your-own",
        "note": "Vigil connects to agent servers you run. It does not host agents.",
    }


@router.post("/servers")
async def connect_agent_server(
    body: ConnectServerRequest,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    if body.connector_id not in _connector_ids():
        from backend.core.errors import AppError

        raise AppError("validation_failed", "Unknown agent server type.", 400)
    if not body.base_url.strip():
        from backend.core.errors import AppError

        raise AppError("validation_failed", "Set the base URL of your agent server.", 400)
    config = {
        "base_url": body.base_url.strip(),
        "auth_style": body.auth_style.strip() or "none",
        "workspace": body.workspace.strip(),
        "model": body.model.strip(),
    }
    if body.auth_header.strip():
        config["auth_header"] = body.auth_header.strip()
    if body.allow_private_network:
        config["allow_private_network"] = "true"
    secrets = {"token": body.token} if body.token else {}
    row = await integration_executor.connect(
        db,
        user_id=current_user.id,
        connector_id=body.connector_id,
        config=config,
        secrets=secrets,
    )
    return {
        "connected": True,
        "connector_id": body.connector_id,
        "status": row.status,
        "health": row.health,
        "detail": row.health_detail,
    }


@router.delete("/servers/{connector_id}")
def disconnect_agent_server(
    connector_id: str,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    removed = integration_executor.disconnect(
        db, user_id=current_user.id, connector_id=connector_id
    )
    return {"disconnected": removed, "connector_id": connector_id}


@router.get("/servers/{connector_id}/sessions")
async def list_sessions(
    connector_id: str,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    sessions = await _run(db, current_user.id, connector_id, "agent.sessions")
    return {"sessions": sessions or [], "connector_id": connector_id}


@router.post("/servers/{connector_id}/sessions")
async def create_session(
    connector_id: str,
    body: PromptRequest,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    params = {"title": body.agent} if body.agent else {}
    session = await _run(
        db, current_user.id, connector_id, "agent.session.create", params
    )
    return {"session": session, "connector_id": connector_id}


@router.get("/servers/{connector_id}/sessions/{session_id}/messages")
async def session_messages(
    connector_id: str,
    session_id: str,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    messages = await _run(
        db,
        current_user.id,
        connector_id,
        "agent.session.messages",
        {"session_id": session_id},
    )
    return {"messages": messages or [], "session_id": session_id}


@router.post("/servers/{connector_id}/sessions/{session_id}/prompt")
async def send_prompt(
    connector_id: str,
    session_id: str,
    body: PromptRequest,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    params = {"session_id": session_id, "text": body.text}
    if body.agent:
        params["agent"] = body.agent
    if body.model:
        params["model"] = body.model
    queued = await _run(db, current_user.id, connector_id, "agent.prompt", params)

    reply = ""
    if isinstance(queued, dict):
        reply = str(queued.get("reply") or "")
    if not reply:
        try:
            result = await _run(
                db,
                current_user.id,
                connector_id,
                "agent.wait",
                {"session_id": session_id},
            )
            reply = _last_reply(result)
        except Exception:
            messages = await _run(
                db,
                current_user.id,
                connector_id,
                "agent.session.messages",
                {"session_id": session_id},
            )
            reply = _last_reply(messages)

    summary = await _summarise(reply, question=body.text)
    return {
        "session_id": session_id,
        "connector_id": connector_id,
        "reply": reply,
        "spoken": summary or reply[:600],
        "summarised": bool(summary),
    }


@router.post("/ask")
async def ask(
    body: AskRequest,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Voice entry point: send one prompt and get a spoken answer back."""
    text = body.text.strip()
    if not text:
        return {"spoken": "I did not catch that.", "session_id": "", "connector_id": ""}

    connected = integration_executor.connected_ids(db, current_user.id)
    available = [cid for cid in _connector_ids() if cid in connected]
    if not available:
        return {
            "spoken": (
                "No agent server is connected yet. Open Connectors, add the "
                "server you run, and I can talk to it."
            ),
            "session_id": "",
            "connector_id": "",
            "needs_setup": True,
        }

    if body.connector_id and body.connector_id not in available:
        return {"spoken": "That agent is not connected. Check Connectors.",
                "session_id": "", "connector_id": "", "needs_setup": True}
    connector_id = body.connector_id or available[0]
    session_id = body.session_id
    if not session_id:
        sessions = await _run(db, current_user.id, connector_id, "agent.sessions")
        if isinstance(sessions, list) and sessions:
            first = sessions[0]
            session_id = str(first.get("id") or "") if isinstance(first, dict) else ""
    if not session_id:
        created = await _run(
            db, current_user.id, connector_id, "agent.session.create", {}
        )
        if isinstance(created, dict):
            session_id = str(created.get("id") or "")

    params = {"session_id": session_id, "text": text}
    queued = await _run(db, current_user.id, connector_id, "agent.prompt", params)
    reply = ""
    if isinstance(queued, dict):
        reply = str(queued.get("reply") or "")
    if not reply:
        try:
            result = await _run(
                db,
                current_user.id,
                connector_id,
                "agent.wait",
                {"session_id": session_id},
            )
            reply = _last_reply(result)
        except Exception:
            messages = await _run(
                db,
                current_user.id,
                connector_id,
                "agent.session.messages",
                {"session_id": session_id},
            )
            reply = _last_reply(messages)

    summary = await _summarise(reply, question=text)
    return {
        "connector_id": connector_id,
        "session_id": session_id,
        "reply": reply,
        "spoken": summary or reply[:600] or "The agent did not answer.",
        "summarised": bool(summary),
    }


@router.get("/providers")
async def provider_status(
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Which LLM is available to summarise agent answers."""
    from backend.config import settings

    providers = []
    if settings.nvidia_api_key:
        providers.append({"name": "nvidia", "model": settings.nvidia_fast_model})
    if settings.nvidia_api_key_2:
        providers.append({"name": "nvidia-2", "model": settings.nvidia_fast_model})
    if settings.groq_api_key:
        providers.append({"name": "groq", "model": settings.groq_model})
    if settings.openai_api_key:
        providers.append({"name": "openai", "model": settings.openai_model})
    return {
        "providers": providers,
        "count": len(providers),
        "summariser": providers[0]["name"] if providers else None,
    }
