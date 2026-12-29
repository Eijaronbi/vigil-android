"""Bring-your-own agent server connectors.

Vigil never hosts a coding agent. The user points Vigil at an agent server
they already run, and Vigil syncs sessions, sends voice prompts, and reads the
agent's answer back.

Three adapters, one contract:

  agent_opencode  - an opencode server (`opencode serve`). Native session API:
                    /api/session, /api/session/{id}/message,
                    /api/session/{id}/prompt, /api/agent.
  agent_acp       - any server speaking the Agent Client Protocol (JSON-RPC
                    2.0): initialize, session/new, session/prompt.
  agent_openai    - any OpenAI-compatible gateway (Claude Code router,
                    LiteLLM, a Codex bridge). Vigil mirrors the history so a
                    session survives between prompts.

Every adapter exposes the same operation ids, so the app and the voice router
do not care which server the user brought.
"""
from __future__ import annotations

import time
from typing import Any

from backend.core.errors import AppError
from backend.integrations.connectors._common import allow_private, base_url, request
from backend.integrations.registry import Connector, Operation, registry

# Sessions Vigil started on servers that do not expose their own session list.
_LOCAL_SESSIONS: dict[tuple[int, str], list[dict[str, Any]]] = {}


def _key(ctx) -> tuple[int, str]:
    return (int(getattr(ctx, "user_id", 0) or 0), str(ctx.connector.id))


def _headers(ctx, extra: dict | None = None) -> dict:
    headers = {"Accept": "application/json", "Content-Type": "application/json"}
    style = str(ctx.config.get("auth_style") or "none").lower()
    token = ctx.secrets.get("token", "") or ctx.secrets.get("api_key", "")
    if style == "bearer" and token:
        headers["Authorization"] = f"Bearer {token}"
    elif style == "basic" and token:
        headers["Authorization"] = f"Basic {token}"
    elif style == "header" and token:
        headers[str(ctx.config.get("auth_header") or "X-Api-Key")] = token
    if extra:
        headers.update(extra)
    return headers


async def _get(ctx, path: str, params: dict | None = None):
    return await ctx.http.request(
        "GET",
        _join(base_url(ctx), path),
        headers=_headers(ctx),
        params=params,
        allow_private=allow_private(ctx),
    )


async def _post(ctx, path: str, body: dict | None = None):
    return await ctx.http.request(
        "POST",
        _join(base_url(ctx), path),
        headers=_headers(ctx),
        json_body=body or {},
        allow_private=allow_private(ctx),
    )


def _join(base: str, path: str) -> str:
    if path.startswith("http://") or path.startswith("https://"):
        return path
    if not path.startswith("/"):
        path = "/" + path
    return base.rstrip("/") + path


def _json(resp) -> Any:
    data = getattr(resp, "json", None)
    if isinstance(data, (dict, list)):
        return data
    try:
        return resp.json()
    except Exception:
        return None


def _as_list(payload: Any, *keys: str) -> list:
    if isinstance(payload, list):
        return payload
    if isinstance(payload, dict):
        for key in keys:
            value = payload.get(key)
            if isinstance(value, list):
                return value
        for value in payload.values():
            if isinstance(value, list):
                return value
    return []


def _session_entry(raw: dict, kind: str) -> dict:
    return {
        "id": str(raw.get("id") or raw.get("sessionId") or raw.get("session_id") or ""),
        "title": str(raw.get("title") or raw.get("name") or raw.get("summary") or "Untitled session"),
        "updated": raw.get("updated") or raw.get("updatedAt") or raw.get("updated_at") or "",
        "kind": kind,
        "source": "server" if kind == "opencode" else "vigil",
    }


def _text_from_parts(parts: Any) -> str:
    if isinstance(parts, str):
        return parts
    if isinstance(parts, list):
        chunks: list[str] = []
        for part in parts:
            if isinstance(part, str):
                chunks.append(part)
            elif isinstance(part, dict):
                if part.get("type") in (None, "text") and part.get("text"):
                    chunks.append(str(part["text"]))
                elif part.get("content") and isinstance(part["content"], str):
                    chunks.append(part["content"])
        return "\n".join(c for c in chunks if c).strip()
    return ""


def _message_text(message: Any) -> str:
    if isinstance(message, str):
        return message
    if not isinstance(message, dict):
        return ""
    role = str(message.get("role") or message.get("type") or "")
    if role in ("assistant", "agent", "model"):
        text = _text_from_parts(message.get("parts"))
        if text:
            return text
        content = message.get("content")
        if isinstance(content, str):
            return content
        if isinstance(content, list):
            return _text_from_parts(content)
    return ""


# --------------------------------------------------------------------------
# opencode server adapter
# --------------------------------------------------------------------------

async def opencode_health(ctx, _params=None):
    payload = _json(await _get(ctx, "/api/info"))
    if payload is None:
        payload = _json(await _get(ctx, "/config"))
    if payload is None:
        raise AppError("unreachable", "The opencode server did not answer.", 502)
    version = payload.get("version") if isinstance(payload, dict) else None
    return {"status": "ok", "detail": f"opencode server reachable ({version or 'unknown version'})."}


async def opencode_sessions(ctx, params):
    payload = _json(await _get(ctx, "/api/session", {"limit": params.get("limit", 50)}))
    items = _as_list(payload, "data", "sessions")
    return [_session_entry(item, "opencode") for item in items if isinstance(item, dict)]


async def opencode_create_session(ctx, params):
    body: dict[str, Any] = {}
    if params.get("title"):
        body["title"] = params["title"]
    payload = _json(await _post(ctx, "/api/session", body))
    if not isinstance(payload, dict) or not payload.get("id"):
        raise AppError("upstream_failed", "The opencode server did not create a session.", 502)
    return _session_entry(payload, "opencode")


async def opencode_messages(ctx, params):
    payload = _json(await _get(ctx, f"/api/session/{params['session_id']}/message"))
    items = _as_list(payload, "data", "messages")
    out = []
    for item in items:
        if not isinstance(item, dict):
            continue
        text = _message_text(item)
        out.append({
            "role": str(item.get("role") or item.get("type") or "assistant"),
            "text": text,
            "time": item.get("time") or item.get("created") or "",
        })
    return out


async def opencode_prompt(ctx, params):
    text = str(params.get("text") or "")
    if not text.strip():
        raise AppError("validation_failed", "Prompt text is empty.", 400)
    body = {"parts": [{"type": "text", "text": text}]}
    if params.get("agent"):
        body["agent"] = params["agent"]
    payload = _json(await _post(ctx, f"/api/session/{params['session_id']}/prompt", body))
    return {
        "queued": True,
        "session_id": params["session_id"],
        "response": payload if isinstance(payload, dict) else {},
    }


async def opencode_wait(ctx, params):
    session_id = params["session_id"]
    try:
        await _post(ctx, f"/api/experimental/session/{session_id}/wait", {})
    except Exception:
        pass
    messages = await opencode_messages(ctx, params)
    replies = [m["text"] for m in messages if m["role"] in ("assistant", "agent") and m["text"]]
    return {"reply": replies[-1] if replies else "", "messages": messages}


async def opencode_agents(ctx, _params=None):
    payload = _json(await _get(ctx, "/api/agent"))
    items = _as_list(payload, "agents")
    out = []
    for item in items:
        if isinstance(item, dict):
            out.append({
                "name": str(item.get("name") or item.get("id") or ""),
                "mode": str(item.get("mode") or "primary"),
                "description": str(item.get("description") or "")[:280],
            })
    return out


async def opencode_abort(ctx, params):
    await _post(ctx, f"/api/session/{params['session_id']}/abort", {})
    return {"aborted": True, "session_id": params["session_id"]}


# --------------------------------------------------------------------------
# Agent Client Protocol adapter (JSON-RPC 2.0)
# --------------------------------------------------------------------------

async def _rpc(ctx, method: str, params: dict | None = None, request_id: int = 1):
    body = {
        "jsonrpc": "2.0",
        "id": request_id,
        "method": method,
        "params": params or {},
    }
    resp = await _post(ctx, "/", body)
    payload = _json(resp)
    if isinstance(payload, dict) and payload.get("error"):
        error = payload["error"]
        message = error.get("message") if isinstance(error, dict) else str(error)
        raise AppError("upstream_failed", f"Agent server error: {message}", 502)
    if isinstance(payload, dict):
        return payload.get("result")
    return payload


async def acp_health(ctx, _params=None):
    result = await _rpc(ctx, "initialize", {
        "protocolVersion": 1,
        "clientCapabilities": {"fs": {"readTextFile": False, "writeTextFile": False}},
    })
    detail = "ACP agent server reachable."
    if isinstance(result, dict):
        info = result.get("agentInfo") or {}
        name = info.get("name") if isinstance(info, dict) else None
        if name:
            detail = f"ACP agent server reachable ({name})."
    return {"status": "ok", "detail": detail}


async def acp_sessions(ctx, _params=None):
    return list(_LOCAL_SESSIONS.get(_key(ctx), []))


async def acp_create_session(ctx, params):
    cwd = str(ctx.config.get("workspace") or "")
    result = await _rpc(ctx, "session/new", {"cwd": cwd, "mcpServers": []}, request_id=2)
    session_id = ""
    if isinstance(result, dict):
        session_id = str(result.get("sessionId") or result.get("session_id") or "")
    if not session_id:
        raise AppError("upstream_failed", "The ACP server did not return a session id.", 502)
    entry = _session_entry({"id": session_id, "title": params.get("title") or "Session"}, "acp")
    sessions = _LOCAL_SESSIONS.setdefault(_key(ctx), [])
    sessions.insert(0, entry)
    return entry


async def acp_prompt(ctx, params):
    text = str(params.get("text") or "")
    if not text.strip():
        raise AppError("validation_failed", "Prompt text is empty.", 400)
    result = await _rpc(ctx, "session/prompt", {
        "sessionId": params["session_id"],
        "prompt": [{"type": "text", "text": text}],
    }, request_id=3)
    reply = ""
    if isinstance(result, dict):
        reply = str(result.get("stopReason") or "")
        blocks = result.get("content") or []
        texts = []
        for block in blocks:
            if isinstance(block, dict) and block.get("type") == "text" and block.get("text"):
                texts.append(str(block["text"]))
        if texts:
            reply = "\n".join(texts)
    entry = {"role": "assistant", "text": reply, "time": int(time.time())}
    store = _LOCAL_SESSIONS.setdefault(_key(ctx), [])
    for item in store:
        if item["id"] == params["session_id"]:
            item["updated"] = int(time.time())
    return {"queued": True, "session_id": params["session_id"], "reply": reply, "messages": [entry]}


async def acp_messages(ctx, params):
    return list(_LOCAL_SESSIONS.get(_key(ctx), []))


# --------------------------------------------------------------------------
# OpenAI-compatible gateway adapter
# --------------------------------------------------------------------------

async def openai_health(ctx, _params=None):
    payload = _json(await _get(ctx, "/models"))
    if payload is None:
        raise AppError("unreachable", "The agent gateway did not answer /models.", 502)
    models = [str(m.get("id")) for m in _as_list(payload, "data") if isinstance(m, dict)]
    return {
        "status": "ok",
        "detail": f"Agent gateway reachable ({len(models)} model(s)).",
        "models": models[:40],
    }


async def openai_sessions(ctx, _params=None):
    return list(_LOCAL_SESSIONS.get(_key(ctx), []))


async def openai_create_session(ctx, params):
    entry = _session_entry(
        {"id": f"vigil-{int(time.time())}", "title": params.get("title") or "Session"},
        "openai",
    )
    sessions = _LOCAL_SESSIONS.setdefault(_key(ctx), [])
    sessions.insert(0, entry)
    _HISTORY.setdefault((_key(ctx), entry["id"]), [])
    return entry


_HISTORY: dict[tuple[tuple[int, str], str], list[dict]] = {}


async def openai_prompt(ctx, params):
    text = str(params.get("text") or "")
    if not text.strip():
        raise AppError("validation_failed", "Prompt text is empty.", 400)
    session_id = params["session_id"]
    history = _HISTORY.setdefault((_key(ctx), session_id), [])
    history.append({"role": "user", "content": text})
    model = str(params.get("model") or ctx.config.get("model") or "")
    if not model:
        raise AppError("config_error", "Set a model in the connector config.", 409)
    payload = _json(await _post(ctx, "/chat/completions", {
        "model": model,
        "messages": history,
        "stream": False,
    }))
    reply = ""
    if isinstance(payload, dict):
        choices = payload.get("choices") or []
        if choices and isinstance(choices[0], dict):
            message = choices[0].get("message") or {}
            reply = str(message.get("content") or "")
    history.append({"role": "assistant", "content": reply})
    return {"queued": False, "session_id": session_id, "reply": reply}


async def openai_messages(ctx, params):
    history = _HISTORY.get((_key(ctx), params["session_id"]), [])
    return [{"role": m["role"], "text": m["content"], "time": 0} for m in history]


# --------------------------------------------------------------------------
# Connector registration
# --------------------------------------------------------------------------

AGENT_SERVER_CONFIG = {
    "base_url": "Base URL of the agent server you run, e.g. http://127.0.0.1:4096",
    "auth_style": "none, bearer, basic, or header.",
    "auth_header": "Header name when auth_style is header.",
    "workspace": "Working directory for new sessions, when the server accepts one.",
    "model": "Model id for OpenAI-compatible gateways.",
    "allow_private_network": "true only for an agent server on your own machine or private network.",
}

AGENT_SERVER_AUTH = {
    "token": "Optional access token or password for the agent server.",
}


def _opencode_connector() -> Connector:
    return Connector(
        id="agent_opencode",
        name="opencode server",
        description="Connect an opencode server you run. Vigil syncs its sessions and sends voice prompts to it.",
        category="agent",
        docs_url="https://opencode.ai/docs/server/",
        auth_fields=AGENT_SERVER_AUTH,
        config_fields=AGENT_SERVER_CONFIG,
        health=opencode_health,
        operations={
            "agent.health": Operation(
                id="agent.health",
                summary="Check that the opencode server answers.",
                handler=opencode_health,
            ),
            "agent.sessions": Operation(
                id="agent.sessions",
                summary="List sessions that exist on the opencode server.",
                handler=opencode_sessions,
                params={"limit": "How many sessions to return."},
                param_types={"limit": "integer"},
            ),
            "agent.session.create": Operation(
                id="agent.session.create",
                summary="Start a new session on the opencode server.",
                handler=opencode_create_session,
                params={"title": "Optional session title."},
                write=True,
            ),
            "agent.session.messages": Operation(
                id="agent.session.messages",
                summary="Read the messages of one session.",
                handler=opencode_messages,
                params={"session_id": "Session id."},
                required=("session_id",),
            ),
            "agent.prompt": Operation(
                id="agent.prompt",
                summary="Send a prompt (for example a voice transcript) to a session.",
                handler=opencode_prompt,
                params={
                    "session_id": "Session id.",
                    "text": "The prompt text.",
                    "agent": "Optional opencode agent to use.",
                },
                required=("session_id", "text"),
                write=True,
            ),
            "agent.wait": Operation(
                id="agent.wait",
                summary="Wait for the agent to finish and read its last answer.",
                handler=opencode_wait,
                params={"session_id": "Session id."},
                required=("session_id",),
            ),
            "agent.agents": Operation(
                id="agent.agents",
                summary="List the agents the opencode server exposes.",
                handler=opencode_agents,
            ),
            "agent.abort": Operation(
                id="agent.abort",
                summary="Stop the agent working on a session.",
                handler=opencode_abort,
                params={"session_id": "Session id."},
                required=("session_id",),
                write=True,
                destructive=True,
            ),
        },
    )


def _acp_operations() -> dict[str, Operation]:
    return {
        "agent.health": Operation(
            id="agent.health",
            summary="Check that the ACP agent server answers.",
            handler=acp_health,
        ),
        "agent.sessions": Operation(
            id="agent.sessions",
            summary="List sessions started through Vigil on this server.",
            handler=acp_sessions,
        ),
        "agent.session.create": Operation(
            id="agent.session.create",
            summary="Start a session on the ACP server.",
            handler=acp_create_session,
            params={"title": "Optional session title."},
            write=True,
        ),
        "agent.prompt": Operation(
            id="agent.prompt",
            summary="Send a prompt to an ACP session.",
            handler=acp_prompt,
            params={"session_id": "Session id.", "text": "The prompt text."},
            required=("session_id", "text"),
            write=True,
        ),
        "agent.session.messages": Operation(
            id="agent.session.messages",
            summary="Read the last answer of an ACP session.",
            handler=acp_messages,
            params={"session_id": "Session id."},
            required=("session_id",),
        ),
    }


def _acp_connector() -> Connector:
    return Connector(
        id="agent_acp",
        name="ACP agent server",
        description="Connect any agent server speaking the Agent Client Protocol (Claude Code, Codex, opencode, ...). Experimental.",
        category="agent",
        docs_url="https://agentclientprotocol.com",
        auth_fields=AGENT_SERVER_AUTH,
        config_fields=AGENT_SERVER_CONFIG,
        health=acp_health,
        operations=_acp_operations(),
    )


def _openai_connector() -> Connector:
    return Connector(
        id="agent_openai",
        name="OpenAI-compatible agent gateway",
        description="Connect any OpenAI-compatible agent gateway (Claude Code router, LiteLLM, Codex bridge). Vigil keeps the session history.",
        category="agent",
        docs_url="https://opencode.ai/docs/server/",
        auth_fields=AGENT_SERVER_AUTH,
        config_fields=AGENT_SERVER_CONFIG,
        health=openai_health,
        operations={
            "agent.health": Operation(
                id="agent.health",
                summary="Check that the gateway answers and list its models.",
                handler=openai_health,
            ),
            "agent.sessions": Operation(
                id="agent.sessions",
                summary="List sessions started through Vigil on this gateway.",
                handler=openai_sessions,
            ),
            "agent.session.create": Operation(
                id="agent.session.create",
                summary="Start a session on the gateway.",
                handler=openai_create_session,
                params={"title": "Optional session title."},
                write=True,
            ),
            "agent.prompt": Operation(
                id="agent.prompt",
                summary="Send a prompt to a gateway session.",
                handler=openai_prompt,
                params={
                    "session_id": "Session id.",
                    "text": "The prompt text.",
                    "model": "Optional model override.",
                },
                required=("session_id", "text"),
                write=True,
            ),
            "agent.session.messages": Operation(
                id="agent.session.messages",
                summary="Read the mirrored history of a gateway session.",
                handler=openai_messages,
                params={"session_id": "Session id."},
                required=("session_id",),
            ),
        },
    )


def _claude_connector() -> Connector:
    return Connector(
        id="claude",
        name="Claude Code",
        description="Connect a Claude Code agent over the Agent Client Protocol. Vigil sends it voice prompts and reads the answers.",
        category="agent",
        docs_url="https://agentclientprotocol.com",
        auth_fields=AGENT_SERVER_AUTH,
        config_fields=AGENT_SERVER_CONFIG,
        health=acp_health,
        operations=_acp_operations(),
    )


def _codex_connector() -> Connector:
    return Connector(
        id="codex",
        name="Codex",
        description="Connect an OpenAI Codex agent over the Agent Client Protocol. Vigil sends it voice prompts and reads the answers.",
        category="agent",
        docs_url="https://agentclientprotocol.com",
        auth_fields=AGENT_SERVER_AUTH,
        config_fields=AGENT_SERVER_CONFIG,
        health=acp_health,
        operations=_acp_operations(),
    )


registry.register(_opencode_connector())
registry.register(_acp_connector())
registry.register(_openai_connector())
registry.register(_claude_connector())
registry.register(_codex_connector())
