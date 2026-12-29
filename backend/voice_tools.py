"""Server-side tools the voice agent can use on its own.

The phone drives the screen. These tools run in the cloud: the web, the agent
servers the user brought (Claude Code, Codex, ChatGPT and friends), and n8n.
"""
from __future__ import annotations

import logging
from typing import Any

from backend.integrations import executor as integration_executor
from backend.jina_service import fetch_url, search_web

log = logging.getLogger("vigil.voice_tools")

AGENT_CONNECTOR_IDS = ("agent_opencode", "agent_acp", "agent_openai")

TOOL_ALIASES = {
    "claude": "agent_acp",
    "claude code": "agent_acp",
    "claude_code": "agent_acp",
    "codex": "agent_acp",
    "acp": "agent_acp",
    "chatgpt": "agent_openai",
    "openai": "agent_openai",
    "gpt": "agent_openai",
    "opencode": "agent_opencode",
    "n8n": "n8n",
}

TOOL_LABELS = {
    "agent_acp": "Claude Code or Codex",
    "agent_openai": "ChatGPT",
    "agent_opencode": "opencode",
    "n8n": "n8n",
}


def _label(connector_id: str) -> str:
    return TOOL_LABELS.get(connector_id, connector_id)


def _clip(value: Any, limit: int) -> str:
    return str(value or "")[:limit]


async def _execute(db, user_id: int, connector_id: str, operation: str, params: dict | None = None):
    envelope = await integration_executor.execute(
        db,
        user_id=user_id,
        connector_id=connector_id,
        operation_id=operation,
        params=params or {},
    )
    if isinstance(envelope, dict) and "data" in envelope:
        return envelope["data"]
    return envelope


async def web_search(query: str) -> str:
    text = await search_web(query)
    return _clip(text, 2500)


async def web_fetch(url: str) -> str:
    text = await fetch_url(url)
    if not text:
        return f"I could not read {url}."
    return _clip(text, 2500)


async def _connected_agent_ids(db, user_id: int) -> list[str]:
    connected = integration_executor.connected_ids(db, user_id)
    return [cid for cid in AGENT_CONNECTOR_IDS if cid in connected]


async def ask_agent(db, user, name: str, task: str) -> str:
    key = _clip(name, 40).strip().lower()
    connector_id = TOOL_ALIASES.get(key)
    if connector_id is None:
        return f"I do not know the tool {name}."
    if connector_id == "n8n":
        return await run_workflow(db, user, task)

    available = await _connected_agent_ids(db, user.id)
    if connector_id not in available:
        if not available:
            return (
                f"{_label(connector_id)} is not connected yet. Open Connectors, add "
                "the server you run, and I can talk to it."
            )
        return (
            f"{_label(connector_id)} is not connected. Connected now: "
            + ", ".join(_label(cid) for cid in available)
            + "."
        )

    task_text = _clip(task, 2000).strip()
    if not task_text:
        return "I did not catch what to ask it."

    session_id = ""
    try:
        sessions = await _execute(db, user.id, connector_id, "agent.sessions")
        if isinstance(sessions, list) and sessions:
            first = sessions[0]
            if isinstance(first, dict):
                session_id = str(first.get("id") or "")
        if not session_id:
            created = await _execute(
                db, user.id, connector_id, "agent.session.create", {}
            )
            if isinstance(created, dict):
                session_id = str(created.get("id") or "")
        queued = await _execute(
            db,
            user.id,
            connector_id,
            "agent.prompt",
            {"session_id": session_id, "text": task_text},
        )
    except Exception as exc:  # noqa: BLE001
        log.warning("voice tool ask_agent failed: %s", exc)
        return f"{_label(connector_id)} did not answer."

    reply = ""
    if isinstance(queued, dict):
        reply = str(queued.get("reply") or "")
    if not reply and session_id:
        try:
            result = await _execute(
                db, user.id, connector_id, "agent.wait", {"session_id": session_id}
            )
            reply = _last_reply(result)
        except Exception:
            try:
                messages = await _execute(
                    db,
                    user.id,
                    connector_id,
                    "agent.session.messages",
                    {"session_id": session_id},
                )
                reply = _last_reply(messages)
            except Exception as exc:  # noqa: BLE001
                log.warning("voice tool agent messages failed: %s", exc)

    if not reply.strip():
        return f"{_label(connector_id)} did not answer yet."

    try:
        from backend.routers.agents import _summarise

        summary = await _summarise(reply, question=task_text)
        if summary.strip():
            return summary.strip()
    except Exception as exc:  # noqa: BLE001
        log.warning("voice tool summary failed: %s", exc)
    return _clip(reply, 900).strip()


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


async def run_workflow(db, user, task: str) -> str:
    if "n8n" not in integration_executor.connected_ids(db, user.id):
        return "n8n is not connected yet. Add your n8n instance in Connectors first."
    try:
        workflows = await _execute(db, user.id, "n8n", "workflows.list", {"limit": 50})
    except Exception as exc:  # noqa: BLE001
        log.warning("voice tool workflow list failed: %s", exc)
        return "n8n did not answer."

    items = workflows if isinstance(workflows, list) else []
    if not items:
        return "There are no workflows in n8n yet."

    needle = _clip(task, 200).strip().lower()
    chosen = None
    for item in items:
        if not isinstance(item, dict):
            continue
        name = str(item.get("name") or "")
        if needle and needle in name.lower():
            chosen = item
            break
    if chosen is None and len(items) == 1:
        chosen = items[0]
    if chosen is None:
        names = ", ".join(
            str(i.get("name") or "") for i in items[:8] if isinstance(i, dict)
        )
        return f"Which workflow do you mean? I can see: {names}."

    workflow_id = str(chosen.get("id") or "")
    name = str(chosen.get("name") or workflow_id)
    try:
        await _execute(
            db,
            user.id,
            "n8n",
            "workflows.trigger",
            {"payload": {"source": "vigil_voice", "request": task}},
        )
    except Exception as exc:  # noqa: BLE001
        log.warning("voice tool workflow trigger failed: %s", exc)
        return f"I could not trigger {name}."
    return f"Started {name} in n8n."


async def run_tool(db, user, tool: str, args: dict) -> str:
    name = _clip(tool, 40).strip().lower()
    if name == "web_search":
        query = _clip(args.get("query") or args.get("text"), 300).strip()
        if not query:
            return "I did not catch what to search for."
        return await web_search(query)
    if name in ("web_fetch", "fetch_page", "open_page"):
        url = _clip(args.get("url") or args.get("text"), 500).strip()
        if not url:
            return "I did not catch which page to open."
        return await web_fetch(url)
    if name in ("ask_agent", "agent"):
        return await ask_agent(
            db, user, _clip(args.get("tool") or args.get("agent"), 40), _clip(args.get("task") or args.get("text"), 2000)
        )
    if name in ("run_workflow", "workflow"):
        return await run_workflow(db, user, _clip(args.get("task") or args.get("text"), 300))
    return f"I do not know the tool {tool}."
