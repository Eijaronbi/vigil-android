"""Voice interpretation for the Vigil command centre.

The app sends a transcript plus what it knows about the device (screen text,
call state, which capabilities exist). This router turns that into a canonical
intent the app can execute locally, or into a spoken reply when the request is
a question rather than a command.

Two paths:
  1. Heuristic parser - always available, no provider needed. Covers torch,
     volume, media, clipboard, screen reading, battery, calls, scrolling.
  2. LLM - used when the heuristic does not match, to map free phrasing onto a
     supported capability. NVIDIA is the provider that actually answers today.
"""
from __future__ import annotations

import json
import logging
import re
from typing import Any

import asyncio
import httpx
from backend.assistant_policy import POLICY
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field

from backend.config import settings
from backend.llm_pool import PoolBusy, llm_pool
from backend.database import get_db
from backend.models import User
from backend.routers.auth import get_current_user
from backend.voice_agent import AGENT_SYSTEM_PROMPT, build_agent_prompt, parse_agent_reply

router = APIRouter(prefix="/api/voice", tags=["voice"])

log = logging.getLogger("vigil.voice")

SUPPORTED_INTENTS = [
    "torch on",
    "torch off",
    "volume up",
    "volume down",
    "mute",
    "volume set N",
    "play music",
    "pause music",
    "next track",
    "previous track",
    "media seek N",
    "read screen",
    "copy TEXT",
    "clipboard read",
    "battery status",
    "call NAME",
    "swipe down slowly",
    "swipe up",
    "tap LABEL",
    "type TEXT",
    "open APP",
    "pause alerts",
    "resume alerts",
    "digest",
    "search QUERY",
    "status",
]


class InterpretRequest(BaseModel):
    transcript: str = ""
    capabilities: list[str] = Field(default_factory=list)
    context: dict[str, Any] = Field(default_factory=dict)
    interactive: bool = False


class InterpretResponse(BaseModel):
    intent: str = ""
    confidence: float = 0.0
    slots: dict[str, Any] = Field(default_factory=dict)
    reply: str | None = None
    source: str = "heuristic"
    error: str | None = None


class SongMatchRequest(BaseModel):
    query: str = ""
    library: list[dict[str, Any]] = Field(default_factory=list)


def _norm(text: str) -> str:
    out = re.sub(r"[^a-z0-9\s]", " ", text.lower())
    out = re.sub(r"\s+", " ", out).strip()
    numbers = {
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13",
        "fourteen": "14", "fifteen": "15", "sixteen": "16",
        "seventeen": "17", "eighteen": "18", "nineteen": "19", "twenty": "20",
        "thirty": "30", "forty": "40", "fifty": "50", "sixty": "60",
    }
    for word, digit in numbers.items():
        out = re.sub(rf"\b{word}\b", digit, out)
    return out


def _heuristic(text: str) -> tuple[str, float, dict[str, Any]] | None:
    t = _norm(text)
    if not t:
        return None

    if re.search(r"\b(torch|flashlight|flash)\b", t):
        on = not re.search(r"\b(off|stop|disable)\b", t)
        return ("torch on" if on else "torch off", 0.95, {"on": on})

    if re.search(r"\b(mute|silence)\b", t):
        return ("mute", 0.9, {})
    m = re.search(r"\bvolume\b.*?\bto\s+(\d+)", t)
    if m:
        return ("volume set N", 0.9, {"level": int(m.group(1))})
    if re.search(r"\b(volume up|turn up .*volume|increase .*volume|raise .*volume)\b", t):
        return ("volume up", 0.9, {})
    if re.search(r"\b(volume down|turn down .*volume|decrease .*volume|lower .*volume)\b", t):
        return ("volume down", 0.9, {})

    if re.search(r"\b(play|resume)\b.*\b(music|song|track)\b", t):
        return ("play music", 0.92, {})
    if re.search(r"\b(pause|stop)\b.*\b(music|song|track|playback)\b", t):
        return ("pause music", 0.92, {})
    if re.search(r"\bnext\b.*\b(song|track)\b", t):
        return ("next track", 0.92, {})
    if re.search(r"\b(previous|last)\b.*\b(song|track)\b", t):
        return ("previous track", 0.92, {})
    m = re.search(r"\b(forward|skip ahead|jump ahead)\b.*?(\d+) second", t)
    if m:
        return ("media seek N", 0.88, {"seconds": int(m.group(2))})
    m = re.search(r"\b(back|rewind)\b.*?(\d+) second", t)
    if m:
        return ("media seek N", 0.88, {"seconds": -int(m.group(2))})

    if re.search(r"\b(read|what.s on|what is on)\b.*\bscreen\b", t):
        return ("read screen", 0.9, {})
    if re.search(r"\bclipboard\b", t) and re.search(r"\b(copy|paste|write)\b", t):
        m = re.search(r"\bcopy\b\s+(.+)$", t)
        return ("copy TEXT", 0.85, {"text": (m.group(1) if m else "")})
    if re.search(r"\bclipboard\b", t):
        return ("clipboard read", 0.85, {})
    if re.search(r"\bbattery\b", t):
        return ("battery status", 0.9, {})

    m = re.search(r"\b(call|dial|ring)\b\s+([a-z0-9 ]+)$", t)
    if m:
        return ("call NAME", 0.85, {"name": m.group(2).strip()})

    if re.search(r"\b(swipe|scroll)\b\s+(up|down)\s+(slowly|slow)\b", t):
        direction = re.search(r"\b(swipe|scroll)\b\s+(up|down)", t).group(2)
        return (f"swipe {direction} slowly", 0.9, {"direction": direction, "slow": True})
    if re.search(r"\b(swipe|scroll)\b\s+(up|down)\b", t):
        direction = re.search(r"\b(swipe|scroll)\b\s+(up|down)", t).group(2)
        return (f"swipe {direction}", 0.88, {"direction": direction})
    m = re.search(r"\btap\b\s+(.+)$", t)
    if m:
        return ("tap LABEL", 0.85, {"target": m.group(1).strip()})
    m = re.search(r"\btype\b\s+(.+)$", t)
    if m:
        return ("type TEXT", 0.8, {"text": m.group(1).strip()})
    m = re.search(r"\bopen\b\s+(.+)$", t)
    if m:
        return ("open APP", 0.82, {"label": m.group(1).strip()})

    if re.search(r"\b(pause|hold|suspend|stop)\b.*\balerts?\b", t):
        return ("pause alerts", 0.9, {})
    if re.search(r"\b(resume|unpause|start)\b.*\balerts?\b", t):
        return ("resume alerts", 0.9, {})
    if re.search(r"\b(digest|brief me|summary)\b", t):
        return ("digest", 0.88, {})
    m = re.search(r"\bsearch\b\s+(.+)$", t)
    if m:
        return ("search QUERY", 0.85, {"query": m.group(1).strip()})
    if re.search(r"\bstatus\b", t):
        return ("status", 0.85, {})

    agent = re.search(
        r"\bask\b\s+(opencode|open code|claude code|claude|codex|cursor|aider|my agent|the agent)\b\s*(.*)$",
        t,
    )
    if agent:
        name = agent.group(1)
        task = agent.group(2).strip()
        if task.startswith("to "):
            task = task[3:].strip()
        return (f"ask {name} to {task}" if task else f"ask {name}", 0.88,
                {"agent": name, "task": task})
    return None


def _providers() -> list[dict]:
    """Provider chain, in failover order.

    The fast NVIDIA model answers in about a second, so it goes first for
    everything a person waits for. The second key is a second bucket. The
    heavy model goes last: it is the best answer but it can take minutes on
    the free tier, which is useless for a voice turn.
    """
    providers: list[dict] = []
    fast_timeout = settings.nvidia_fast_timeout_ms / 1000
    preferred = settings.preferred_llm()
    if preferred:
        providers.append({**preferred, "timeout": fast_timeout})
    if settings.nvidia_api_key and (not preferred or preferred["model"] != settings.nvidia_fast_model):
        providers.append({
            "name": "nvidia-fast",
            "api_key": settings.nvidia_api_key,
            "model": settings.nvidia_fast_model,
            "base_url": settings.nvidia_base_url,
            "timeout": fast_timeout,
        })
    if settings.nvidia_api_key_2:
        providers.append({
            "name": "nvidia-fast-2",
            "api_key": settings.nvidia_api_key_2,
            "model": settings.nvidia_fast_model,
            "base_url": settings.nvidia_base_url,
            "timeout": fast_timeout,
        })
    if settings.groq_api_key:
        providers.append({
            "name": "groq",
            "api_key": settings.groq_api_key,
            "model": settings.groq_model,
            "base_url": "https://api.groq.com/openai/v1",
            "timeout": fast_timeout,
        })
    if settings.openrouter_api_key:
        providers.append({
            "name": "openrouter",
            "api_key": settings.openrouter_api_key,
            "model": settings.openrouter_model,
            "base_url": settings.openrouter_base_url,
            "timeout": fast_timeout,
        })
    if settings.gmi_api_key:
        providers.append({
            "name": "gmi",
            "api_key": settings.gmi_api_key,
            "model": settings.gmi_model,
            "base_url": settings.gmi_base_url,
            "timeout": fast_timeout,
        })
    if settings.openai_api_key:
        providers.append({
            "name": "openai",
            "api_key": settings.openai_api_key,
            "model": settings.openai_model,
            "base_url": settings.openai_base_url,
            "timeout": fast_timeout,
        })
    if settings.nvidia_api_key and settings.nvidia_model != settings.nvidia_fast_model:
        providers.append({
            "name": "nvidia-deep",
            "api_key": settings.nvidia_api_key,
            "model": settings.nvidia_model,
            "base_url": settings.nvidia_base_url,
            "timeout": settings.nvidia_deep_timeout_ms / 1000,
        })
    return providers


async def _llm_interpret(
    transcript: str,
    capabilities: list[str],
    context: dict[str, Any],
    user=None,
) -> dict | None:
    providers = _providers()
    if not providers:
        return None

    pool_key = f"user:{getattr(user, 'id', 0)}"
    role = "admin" if getattr(user, "auth_method", "") == "admin" else "user"
    got_slot = await llm_pool.acquire(pool_key, role)
    if not got_slot:
        log.warning("the shared model pool is full; the interpretation waits")
        return None

    screen = (context.get("screen") or "")[:1500]
    prompt = (
        "You route voice commands for an Android assistant called Vigil.\n"
        f"Supported intents: {', '.join(SUPPORTED_INTENTS)}\n"
        f"Device capabilities available: {', '.join(capabilities) or 'unknown'}\n"
        f"Current screen text: {screen or 'unavailable'}\n"
        f"Call state: {context.get('call_state') or 'unknown'}\n"
        f"User said: {transcript}\n\n"
        "Reply with JSON only: "
        '{"intent":"<one supported intent or empty>","confidence":<0-1>,'
        '"slots":{},"reply":"<short spoken answer, or empty if it is a command>"}\n'
        "Only use an intent from the supported list. If it is a question rather "
        "than a command, set intent to an empty string and answer in reply."
    )
    body = {
        "model": providers[0]["model"],
        "messages": [
            {"role": "system", "content": POLICY + "You output strict JSON only. For unsupported actions return an empty intent and explain in reply."},
            {"role": "user", "content": prompt},
        ],
        "temperature": 0.1,
        "max_tokens": 300,
    }

    last_error = ""
    for cfg in providers:
        try:
            async with httpx.AsyncClient() as client:
                resp = await client.post(
                    f"{cfg['base_url'].rstrip('/')}/chat/completions",
                    headers={
                        "Authorization": f"Bearer {cfg['api_key']}",
                        "Content-Type": "application/json",
                    },
                    json={**body, "model": cfg["model"]},
                    timeout=cfg.get("timeout", 30),
                )
            if resp.status_code != 200:
                last_error = f"{cfg['name']}:{resp.status_code}"
                log.warning(
                    "voice llm provider %s failed with HTTP %s",
                    cfg["name"], resp.status_code,
                )
                continue
            try:
                content = resp.json()["choices"][0]["message"].get("content") or ""
            except Exception:
                last_error = f"{cfg['name']}:bad_payload"
                log.warning("voice llm provider %s returned an unusable payload", cfg["name"])
                continue
            match = re.search(r"\{.*\}", content, re.S)
            if not match:
                last_error = f"{cfg['name']}:no_json"
                continue
            data = json.loads(match.group(0))
            await llm_pool.release(pool_key, role)
            return {
                "intent": str(data.get("intent") or ""),
                "confidence": float(data.get("confidence") or 0),
                "slots": data.get("slots") if isinstance(data.get("slots"), dict) else {},
                "reply": (str(data.get("reply")) if data.get("reply") else None),
            }
        except Exception as exc:  # noqa: BLE001
            last_error = f"{cfg['name']}:{type(exc).__name__}"
            log.warning("voice llm provider %s failed: %s", cfg["name"], type(exc).__name__)
            continue
    await llm_pool.release(pool_key, role)
    log.warning("voice interpretation llm failed: %s", last_error)
    return None


@router.post("/match-song")
async def match_song(
    payload: SongMatchRequest,
    current_user: User = Depends(get_current_user),
) -> dict[str, Any]:
    """Pick the track on the phone that is closest to what was said.

    The phone sends its own MediaStore library, so the answer is always about a
    file that really exists on this device. Deterministic token scoring runs
    first; when it is not confident the model is asked to choose from the same
    list and to name the other close tracks.
    """
    query = payload.query.strip()
    library = payload.library
    if not query or not library:
        return {"id": None, "title": "", "confidence": 0.0, "source": "none"}

    ranked = sorted(
        library,
        key=lambda row: _song_score(query, row),
        reverse=True,
    )
    best = ranked[0]
    best_score = _song_score(query, best)
    alternatives = [
        str(row.get("title") or "")
        for row in ranked[1:4]
        if _song_score(query, row) > 0.1
    ]

    if best_score >= 0.75:
        return {
            "id": best.get("id"),
            "title": best.get("title"),
            "artist": best.get("artist", ""),
            "confidence": round(best_score, 3),
            "alternatives": alternatives,
            "source": "tokens",
        }

    model = await _llm_match_song(query, library, user=current_user)
    if model:
        if model.get("id") is not None:
            return model
        if best_score < 0.35:
            return model

    if best_score < 0.35:
        return {
            "id": None,
            "title": "",
            "artist": "",
            "confidence": 0.0,
            "alternatives": [],
            "source": "none",
        }

    return {
        "id": best.get("id"),
        "title": best.get("title"),
        "artist": best.get("artist", ""),
        "confidence": round(best_score, 3),
        "alternatives": alternatives,
        "source": "tokens",
    }


def _song_tokens(value: str) -> set[str]:
    text = re.sub(r"[^a-z0-9\s]", " ", (value or "").lower())
    return {word for word in text.split() if len(word) > 1}


def _song_score(query: str, row: dict[str, Any]) -> float:
    wanted = _song_tokens(query)
    if not wanted:
        return 0.0
    title = _song_tokens(str(row.get("title") or ""))
    artist = _song_tokens(str(row.get("artist") or ""))
    album = _song_tokens(str(row.get("album") or ""))
    if wanted.issubset(title):
        return 1.0
    overlap = len(wanted & title)
    if overlap == 0:
        return 0.0
    score = 0.8 * (overlap / len(wanted))
    if wanted & artist:
        score += 0.15
    if wanted & album:
        score += 0.05
    return min(score, 0.99)


async def _llm_match_song(
    query: str,
    library: list[dict[str, Any]],
    user=None,
) -> dict[str, Any] | None:
    providers = _providers()
    if not providers:
        return None

    pool_key = f"user:{getattr(user, 'id', 0)}"
    role = "admin" if getattr(user, "auth_method", "") == "admin" else "user"
    got_slot = await llm_pool.acquire(pool_key, role)
    if not got_slot:
        return None

    lines = []
    for row in library[:120]:
        title = str(row.get("title") or "").strip()
        if not title:
            continue
        artist = str(row.get("artist") or "").strip()
        lines.append(f"- {title}" + (f" — {artist}" if artist else ""))
    if not lines:
        await llm_pool.release(pool_key, role)
        return None

    prompt = (
        "You match a spoken song request to the music library on an Android "
        "phone.\n"
        f"The person said: {query}\n"
        "The library on this phone:\n"
        + "\n".join(lines)
        + "\n\nChoose the single closest track. Filenames can be noisy, so match "
        "on the song title and artist, not on file extensions or site names. "
        "A request that shares most of the words of a title counts as a match, "
        "even when the request has extra words or is misspelled. For example "
        "'deep within the soul' matches 'Sunborn - Deep Within'. "
        "Reply with JSON only: "
        '{"title":"<exact title from the list>","artist":"<artist or empty>",'
        '"alternatives":["<other close title from the list>"],'
        '"confidence":<0-1>}\n'
        "Only set the title to an empty string when no title in the list is "
        "related to the request at all."
    )
    body = {
        "messages": [
            {"role": "system", "content": "You output strict JSON only."},
            {"role": "user", "content": prompt},
        ],
        "temperature": 0.0,
        "max_tokens": 300,
    }

    last_error = ""
    for cfg in providers:
        try:
            async with httpx.AsyncClient() as client:
                resp = await client.post(
                    f"{cfg['base_url'].rstrip('/')}/chat/completions",
                    headers={
                        "Authorization": f"Bearer {cfg['api_key']}",
                        "Content-Type": "application/json",
                    },
                    json={**body, "model": cfg["model"]},
                    timeout=cfg.get("timeout", 30),
                )
            if resp.status_code != 200:
                last_error = f"{cfg['name']}:{resp.status_code}"
                continue
            content = resp.json()["choices"][0]["message"].get("content") or ""
            match = re.search(r"\{.*\}", content, re.S)
            if not match:
                last_error = f"{cfg['name']}:no_json"
                continue
            data = json.loads(match.group(0))
            title = str(data.get("title") or "").strip()
            if not title:
                await llm_pool.release(pool_key, role)
                return {
                    "id": None,
                    "title": "",
                    "confidence": 0.0,
                    "alternatives": [],
                    "source": f"{cfg['name']}:no_match",
                }
            chosen = None
            for row in library:
                if str(row.get("title") or "").strip().lower() == title.lower():
                    chosen = row
                    break
            if chosen is None:
                for row in library:
                    if title.lower() in str(row.get("title") or "").lower():
                        chosen = row
                        break
            if chosen is None:
                last_error = f"{cfg['name']}:title_not_in_library"
                continue
            raw_alternatives = data.get("alternatives")
            alternatives = []
            if isinstance(raw_alternatives, list):
                for alt in raw_alternatives[:3]:
                    alt_title = str(alt or "").strip()
                    if alt_title:
                        alternatives.append(alt_title)
            await llm_pool.release(pool_key, role)
            return {
                "id": chosen.get("id"),
                "title": chosen.get("title"),
                "artist": chosen.get("artist", ""),
                "confidence": float(data.get("confidence") or 0.7),
                "alternatives": alternatives,
                "source": cfg["name"],
            }
        except Exception as exc:  # noqa: BLE001
            last_error = f"{cfg['name']}:{type(exc).__name__}"
            log.warning("song match provider %s failed: %s", cfg["name"], type(exc).__name__)
            continue
    await llm_pool.release(pool_key, role)
    log.warning("song match llm failed: %s", last_error)
    return None


@router.get("/commands")
async def voice_commands(current_user: User = Depends(get_current_user)):
    """The command catalogue the phone shows. Every entry says what it needs
    and whether it is ready right now, so the UI never lists dead commands."""
    from backend.routers.connectors import SOURCE_SPECS, _source_state
    from backend.routers import sources as sources_mod
    from backend.database import SessionLocal
    from backend.models import Group

    with SessionLocal() as db:
        whatsapp = {"linked": False, "state": "unknown"}
        try:
            import httpx

            async with httpx.AsyncClient(timeout=4) as client:
                resp = await client.get(
                    f"{settings.wa_bridge_url}/status",
                    params={"sid": str(current_user.id)},
                )
                whatsapp = resp.json()
        except Exception:
            whatsapp = {"linked": False, "state": "unreachable"}
        groups = db.query(Group).filter(
            Group.user_id == current_user.id, Group.source == "telegram"
        ).all()
        states = {
            spec["source"]: _source_state(
                spec["source"], current_user, db, whatsapp, groups, []
            )
            for spec in SOURCE_SPECS
        }

    def linked(source: str) -> bool:
        return bool(states.get(source, {}).get("linked"))

    commands = [
        {
            "phrase": "pause alerts",
            "does": "silences spoken alerts for 15 minutes",
            "needs": [],
            "ready": True,
        },
        {
            "phrase": "resume alerts",
            "does": "brings spoken alerts back",
            "needs": [],
            "ready": True,
        },
        {
            "phrase": "what is urgent",
            "does": "lists the high-importance messages waiting",
            "needs": [],
            "ready": True,
        },
        {
            "phrase": "check the sales group",
            "does": "summarises the group from today",
            "needs": ["telegram"],
            "ready": linked("telegram"),
            "hint": "connect Telegram to use this",
        },
        {
            "phrase": "reply to @name",
            "does": "drafts the reply and sends it through the connected chat",
            "needs": ["telegram", "whatsapp", "discord", "slack"],
            "ready": any(linked(s) for s in ("telegram", "whatsapp", "discord", "slack")),
            "hint": "connect a chat app to send replies",
        },
        {
            "phrase": "read my whatsapp messages",
            "does": "reads the latest WhatsApp chat out loud",
            "needs": ["whatsapp"],
            "ready": linked("whatsapp"),
            "hint": "link WhatsApp from the Connectors tab",
        },
        {
            "phrase": "check my inbox",
            "does": "summarises the newest Gmail messages",
            "needs": ["gmail"],
            "ready": linked("gmail"),
            "hint": "connect Gmail to use this",
        },
        {
            "phrase": "what did my feeds say",
            "does": "summarises the newest RSS items",
            "needs": ["rss"],
            "ready": linked("rss"),
            "hint": "add an RSS feed to use this",
        },
        {
            "phrase": "search my messages",
            "does": "searches everything Vigil has stored",
            "needs": [],
            "ready": True,
        },
        {
            "phrase": "set a monitor on @name",
            "does": "keeps an eye on a profile and tells you about it",
            "needs": ["x", "instagram", "facebook"],
            "ready": any(linked(s) for s in ("x", "instagram", "facebook")),
            "hint": "connect a public profile to use this",
        },
    ]
    return {"commands": commands, "sources": states}


@router.get("/providers")
async def provider_status(_: int = Depends(get_current_user)) -> dict:
    providers = [{"name": p["name"], "model": p["model"]} for p in _providers()]
    return {
        "providers": providers,
        "count": len(providers),
        "supported_intents": SUPPORTED_INTENTS,
    }


class AgentTurnRequest(BaseModel):
    transcript: str = ""
    goal: str = ""
    pending_question: str = ""
    history: list[dict[str, Any]] = Field(default_factory=list)
    facts: dict[str, Any] = Field(default_factory=dict)
    screen_text: str = ""
    screen_nodes: list[dict[str, Any]] = Field(default_factory=list)
    apps: list[dict[str, Any]] = Field(default_factory=list)
    contacts: list[dict[str, Any]] = Field(default_factory=list)
    capabilities: list[str] = Field(default_factory=list)
    executed: list[dict[str, Any]] = Field(default_factory=list)
    connectors: list[dict[str, Any]] = Field(default_factory=list)
    mode: str = "start"


class AgentTurnResponse(BaseModel):
    action: str = "answer"
    goal: str = ""
    spoken: str = ""
    question: str = ""
    steps: list[dict[str, Any]] = Field(default_factory=list)
    confidence: float = 0.0
    source: str = "none"
    error: str | None = None


TOOL_STEP_ACTIONS = {"web_search", "web_fetch", "ask_agent", "run_workflow"}


async def _llm_agent_turn(
    payload: AgentTurnRequest,
    db=None,
    user=None,
) -> dict | None:
    providers = _providers()
    if not providers:
        return None

    pool_key = f"user:{getattr(user, 'id', 0)}"
    role = "admin" if getattr(user, "auth_method", "") == "admin" else "user"
    got_slot = await llm_pool.acquire(pool_key, role)
    if not got_slot:
        log.warning("the shared model pool is full; the agent turn waits")
        return None

    prompt = build_agent_prompt(payload.model_dump())
    body = {
        "model": providers[0]["model"],
        "messages": [
            {"role": "system", "content": AGENT_SYSTEM_PROMPT},
            {"role": "user", "content": prompt},
        ],
        "temperature": 0.1,
        "max_tokens": 800,
    }

    last_error = ""
    for cfg in providers:
        try:
            async with httpx.AsyncClient() as client:
                resp = await client.post(
                    f"{cfg['base_url'].rstrip('/')}/chat/completions",
                    headers={
                        "Authorization": f"Bearer {cfg['api_key']}",
                        "Content-Type": "application/json",
                    },
                    json={**body, "model": cfg["model"]},
                    timeout=cfg.get("timeout", 60),
                )
            if resp.status_code != 200:
                last_error = f"{cfg['name']}:{resp.status_code}"
                log.warning(
                    "voice agent provider %s failed with HTTP %s",
                    cfg["name"], resp.status_code,
                )
                continue
            try:
                content = resp.json()["choices"][0]["message"].get("content") or ""
            except Exception:
                last_error = f"{cfg['name']}:bad_payload"
                log.warning("voice agent provider %s returned an unusable payload", cfg["name"])
                continue
            match = re.search(r"\{.*\}", content, re.S)
            if not match:
                last_error = f"{cfg['name']}:no_json"
                continue
            data = json.loads(match.group(0))
            parsed = parse_agent_reply(json.dumps(data))
            if parsed is None:
                last_error = f"{cfg['name']}:unparseable"
                log.warning("voice agent provider %s reply could not be parsed", cfg["name"])
                continue
            parsed["source"] = f"llm:{cfg['name']}"
            await llm_pool.release(pool_key, role)
            return parsed
        except Exception as exc:  # noqa: BLE001
            last_error = f"{cfg['name']}:{type(exc).__name__}"
            log.warning("voice agent provider %s failed: %s", cfg["name"], type(exc).__name__)
            continue
    await llm_pool.release(pool_key, role)
    log.warning("voice agent llm failed: %s", last_error)
    return None


async def _run_tools(
    parsed: dict,
    payload: AgentTurnRequest,
    db,
    user,
) -> dict | None:
    """Run the cloud tools the plan asked for and answer with the result.

    The phone never sees these steps: they run here and the model turns the
    result into one spoken answer.
    """
    steps = parsed.get("steps") or []
    tool_steps = [s for s in steps if s.get("action") in TOOL_STEP_ACTIONS]
    if not tool_steps or db is None or user is None:
        return None

    from backend.voice_tools import run_tool

    results: list[str] = []
    for step in tool_steps:
        outcome = await run_tool(db, user, step.get("action", ""), step)
        results.append(f"{step.get('action')}: {outcome}")

    facts = dict(payload.facts or {})
    facts["tool_results"] = results
    follow_up = payload.model_copy(update={"facts": facts})
    follow_up = follow_up.model_copy(
        update={
            "history": list(payload.history or [])
            + [{"role": "user", "text": payload.transcript}]
            + [{"role": "assistant", "text": "\n".join(results)}]
        }
    )
    answer = await _llm_agent_turn(follow_up, db, user)
    if answer is None:
        return {
            "action": "answer",
            "goal": parsed.get("goal", ""),
            "spoken": results[0] if results else "I could not finish that.",
            "question": "",
            "steps": [],
            "confidence": 0.5,
            "source": "tool",
        }
    answer["steps"] = []
    answer["source"] = f"{answer.get('source', 'llm')}+tools"
    return answer


@router.post("/turn", response_model=AgentTurnResponse)
async def agent_turn(
    payload: AgentTurnRequest,
    db=Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> AgentTurnResponse:
    """Plan the next move for an interactive, LLM-driven voice session.

    The phone sends what the user said plus what it can see. The backend owns
    the system prompt and returns either a plan of device steps, a clarifying
    question, or a spoken answer.
    """
    transcript = payload.transcript.strip()
    if not transcript:
        return AgentTurnResponse(error="empty transcript")

    result = await _llm_agent_turn(payload, db, current_user)
    if result:
        tool_answer = await _run_tools(result, payload, db, current_user)
        if tool_answer:
            result = tool_answer
        return AgentTurnResponse(
            action=result["action"],
            goal=result["goal"],
            spoken=result["spoken"],
            question=result["question"],
            steps=result["steps"],
            confidence=result["confidence"],
            source=result["source"],
        )

    return AgentTurnResponse(
        action="clarify",
        spoken="I did not quite catch that. Could you say it again?",
        question="What should I do?",
        source="none",
        error="no provider returned a usable plan",
    )


@router.post("/interpret", response_model=InterpretResponse)
async def interpret(
    payload: InterpretRequest,
    current_user: User = Depends(get_current_user),
) -> InterpretResponse:
    transcript = payload.transcript.strip()
    if not transcript:
        return InterpretResponse(error="empty transcript")

    match = _heuristic(transcript)
    if match:
        intent, confidence, slots = match
        return InterpretResponse(
            intent=intent,
            confidence=confidence,
            slots=slots,
            source="heuristic",
        )

    llm = await _llm_interpret(
        transcript, payload.capabilities, payload.context, user=current_user
    )
    if llm:
        return InterpretResponse(
            intent=llm["intent"],
            confidence=llm["confidence"],
            slots=llm["slots"],
            reply=llm["reply"],
            source="llm",
        )

    return InterpretResponse(
        intent="",
        confidence=0.0,
        source="none",
        error="no provider and no heuristic match",
    )


ASSEMBLYAI_BASE = "https://api.assemblyai.com/v2"
ASSEMBLYAI_SYNC_BASE = "https://sync.assemblyai.com/v1"
ASSEMBLYAI_SYNC_MODEL = "universal-3-6-pro"
# AssemblyAI text-to-speech lives on its own host, not api.assemblyai.com.
ASSEMBLYAI_TTS_BASE = "https://tts.us.assemblyai.com/v1/speech"
ASSEMBLYAI_TTS_VOICE = "aai-montgomery"
ASSEMBLYAI_TTS_CONTAINER = "wav"
MAX_TTS_CHARS = 4000


@router.get("/engines")
async def voice_engines(_: int = Depends(get_current_user)) -> dict[str, Any]:
    """The speech engines the phone can use, and what is actually wired."""
    return {
        # AssemblyAI is the primary engine. On-device Google speech is only
        # advertised as the offline fallback when no key is configured.
        "stt": [
            {
                "id": "assemblyai",
                "label": "AssemblyAI Cloud (default)",
                "detail": "cloud transcription, best with noise and accents",
                "available": bool(settings.assemblyai_api_key),
            },
            {
                "id": "device",
                "label": "On-device (offline fallback)",
                "detail": "runs on the phone, works with no network",
            },
        ],
        "tts": {
            "engine": "assemblyai" if settings.assemblyai_api_key else "device",
            "detail": (
                "AssemblyAI speech"
                if settings.assemblyai_api_key
                else "On-device fallback TTS (no AssemblyAI key configured)"
            ),
            "assemblyai_available": bool(settings.assemblyai_api_key),
        },
        "assemblyai_configured": bool(settings.assemblyai_api_key),
        # Provider order used for interpretation and planning.
        "llm_providers": [
            {"id": item["name"], "model": item["model"], "role": "fallback" if i else "primary"}
            for i, item in enumerate(_providers())
        ],
    }


async def _assemblyai_sync(
    client: httpx.AsyncClient, payload: bytes, mime: str, key: str
) -> str | None:
    """One-shot transcription on AssemblyAI's sync endpoint."""
    try:
        resp = await client.post(
            f"{ASSEMBLYAI_SYNC_BASE}/transcribe",
            headers={"Authorization": key, "X-AAI-Model": ASSEMBLYAI_SYNC_MODEL},
            files={"audio": ("clip", payload, mime)},
            timeout=45,
        )
    except httpx.HTTPError:
        return None
    if resp.status_code != 200:
        log.warning("assemblyai sync returned HTTP %s", resp.status_code)
        return None
    try:
        return (resp.json().get("text") or "").strip()
    except Exception:
        return None


async def _assemblyai_async(
    client: httpx.AsyncClient, payload: bytes, key: str
) -> str:
    """Upload then poll, used when the sync endpoint is unavailable."""
    headers = {"authorization": key}
    upload = await client.post(
        f"{ASSEMBLYAI_BASE}/upload",
        headers={**headers, "content-type": "application/octet-stream"},
        content=payload,
    )
    upload.raise_for_status()
    audio_url = upload.json().get("upload_url")
    if not audio_url:
        raise HTTPException(status_code=502, detail="upload failed")
    create = await client.post(
        f"{ASSEMBLYAI_BASE}/transcript",
        headers=headers,
        json={"audio_url": audio_url},
    )
    create.raise_for_status()
    transcript_id = create.json().get("id")
    if not transcript_id:
        raise HTTPException(status_code=502, detail="transcript create failed")
    for _ in range(40):
        poll = await client.get(
            f"{ASSEMBLYAI_BASE}/transcript/{transcript_id}",
            headers=headers,
        )
        poll.raise_for_status()
        body = poll.json()
        status = body.get("status")
        if status == "completed":
            return (body.get("text") or "").strip()
        if status == "error":
            raise HTTPException(
                status_code=502,
                detail=body.get("error") or "transcription failed",
            )
        await asyncio.sleep(1.5)
    raise HTTPException(status_code=504, detail="transcription timed out")


@router.post("/stt")
async def stt(
    request: Request,
    current_user: User = Depends(get_current_user),
) -> dict[str, Any]:
    """Cloud speech-to-text (AssemblyAI).

    The device records audio and posts it here when cloud recognition is
    selected. The provider key stays on the server and is never shipped to the
    app.
    """
    key = settings.assemblyai_api_key
    if not key:
        raise HTTPException(status_code=503, detail="cloud ASR not configured")
    payload = await request.body()
    if not payload:
        raise HTTPException(status_code=400, detail="empty audio")
    mime = (request.headers.get("content-type") or "audio/wav").split(";")[0].strip()
    if not mime.startswith("audio/"):
        mime = "audio/wav"
    try:
        async with httpx.AsyncClient(timeout=60) as client:
            text = await _assemblyai_sync(client, payload, mime, key)
            if text is not None:
                return {"text": text, "source": "assemblyai-sync"}
            text = await _assemblyai_async(client, payload, key)
            return {"text": text, "source": "assemblyai"}
    except HTTPException:
        raise
    except httpx.HTTPError as exc:
        log.warning("assemblyai stt failed: %s", exc)
        raise HTTPException(status_code=502, detail="assemblyai request failed") from exc


@router.post("/tts")
async def tts(
    request: Request,
    current_user: User = Depends(get_current_user),
) -> Response:
    """Cloud text-to-speech (AssemblyAI).

    Returns a WAV body so the phone can play it through its own media player.
    The provider key stays on the server and is never shipped to the app. When
    no key is configured the app falls back to on-device speech.
    """
    key = settings.assemblyai_api_key
    if not key:
        raise HTTPException(status_code=503, detail="cloud TTS not configured")

    raw = await request.body()
    try:
        body = json.loads(raw.decode("utf-8")) if raw else {}
    except Exception:
        body = {}

    text = (body.get("text") or "").strip()
    if not text:
        raise HTTPException(status_code=400, detail="text required")
    if len(text) > MAX_TTS_CHARS:
        text = text[:MAX_TTS_CHARS]

    payload = {
        "text": text,
        "voice_id": body.get("voice_id") or ASSEMBLYAI_TTS_VOICE,
        "container": ASSEMBLYAI_TTS_CONTAINER,
        "stream": False,
    }
    language = body.get("language")
    if language:
        payload["language"] = language
    model_id = body.get("model_id")
    if model_id:
        payload["model_id"] = model_id

    headers = {"Authorization": key, "Content-Type": "application/json"}
    try:
        async with httpx.AsyncClient(timeout=45) as client:
            resp = await client.post(
                ASSEMBLYAI_TTS_BASE, headers=headers, json=payload
            )
    except httpx.HTTPError as exc:
        log.warning("assemblyai tts failed: %s", exc)
        raise HTTPException(status_code=502, detail="assemblyai request failed") from exc

    if resp.status_code != 200:
        log.warning("assemblyai tts returned HTTP %s", resp.status_code)
        raise HTTPException(
            status_code=502,
            detail="assemblyai speech synthesis failed (%s)" % resp.status_code,
        )

    audio = resp.content
    if not audio:
        raise HTTPException(status_code=502, detail="empty speech audio")

    return Response(
        content=audio,
        media_type=resp.headers.get("content-type") or "audio/wav",
        headers={
            "x-tts-model": resp.headers.get("x-tts-model", ""),
            "x-tts-voice-id": resp.headers.get("x-tts-voice-id", ""),
            "cache-control": "no-store",
        },
    )
