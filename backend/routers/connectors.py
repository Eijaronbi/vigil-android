from __future__ import annotations

import time
from typing import Any

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel
from sqlalchemy import desc, select
from sqlalchemy.orm import Session

from backend.config import settings
from backend.database import get_db
from backend.models import Group, Message, MonitorTarget, User
from backend.routers.auth import get_current_user

router = APIRouter(prefix="/api/connectors", tags=["connectors"])

CONNECTOR_LABELS = {
    "whatsapp": "WhatsApp",
    "telegram": "Telegram",
    "gmail": "Gmail",
    "slack": "Slack",
    "discord": "Discord",
    "rss": "RSS",
    "x": "X / Twitter",
    "instagram": "Instagram",
    "facebook": "Facebook",
}

# Every source the phone can connect, the modes each one accepts and whether
# it can carry conversations. The app renders this catalogue instead of
# guessing, so the UI always matches what the backend can really do.
VIGIL_TELEGRAM_BOT = "Vigil_watch_bot"

SOURCE_SPECS: list[dict[str, Any]] = [
    {
        "source": "whatsapp",
        "mode_labels": {
            "device": "Link this phone (QR code)",
            "api": "Connect Cloud API",
            "watch": "Watch a number or group",
        },
        "label": "WhatsApp",
        "modes": ["device", "api", "watch"],
        "supports_chats": True,
        "chat_fields": ["token", "phone"],
        "mode_fields": {
            "device": [],
            "api": [
                {"key": "token", "label": "access token", "hint": "from the Meta developer console"},
                {"key": "phone", "label": "phone number id", "hint": "from the Meta developer console"},
                {"key": "verify_token", "label": "verify token", "hint": "the token you chose for the webhook"},
            ],
            "watch": [
                {"key": "target", "label": "number, name or group", "hint": "who should Vigil watch"},
            ],
        },
        "steps": {
            "device": [
                "Open WhatsApp on this phone",
                "Tap your profile picture, then Settings",
                "Tap Linked devices, then Link a device",
                "Scan the QR code below with this phone",
                "Wait for WhatsApp to say Linked - Vigil can then read and send your chats",
            ],
            "api": [
                "Open developers.facebook.com and create a Business app",
                "Add the WhatsApp product and set up a test phone number",
                "In the WhatsApp API setup, generate a permanent access token",
                "Copy the phone number id and the verify token you chose",
                "Paste both below",
            ],
            "watch": [
                "Type the number, contact or group Vigil should watch",
                "Vigil speaks up when something important arrives there",
            ],
        },
    },
    {
        "source": "telegram",
        "mode_labels": {
            "token": "Connect bot token",
            "watch": "Watch a group or person",
        },
        "label": "Telegram",
        "modes": ["token", "watch"],
        "supports_chats": True,
        "chat_fields": ["token"],
        "bot_username": VIGIL_TELEGRAM_BOT,
        "bot_url": f"https://t.me/{VIGIL_TELEGRAM_BOT}",
        "mode_fields": {
            "token": [
                {"key": "token", "label": "bot token", "hint": "from @BotFather"},
            ],
            "watch": [
                {"key": "target", "label": "group, channel or person", "hint": "name or @handle"},
            ],
        },
        "steps": {
            "token": [
                "Open Telegram and search for @BotFather",
                "Send the command /newbot, then pick a name and a username",
                "BotFather replies with a bot token - copy it",
                "Paste the token below",
                "Open your new bot chat and press Start so it can message you",
            ],
            "watch": [
                f"Add @{VIGIL_TELEGRAM_BOT} to every group you want watched",
                "In the group settings, make it an admin with read access",
                "Type the group, channel or person below",
            ],
        },
    },
    {
        "source": "discord",
        "mode_labels": {
            "token": "Connect bot token",
            "watch": "Watch a channel",
        },
        "label": "Discord",
        "modes": ["token", "watch"],
        "supports_chats": False,
        "chat_fields": ["token"],
        "mode_fields": {
            "token": [
                {"key": "token", "label": "bot token", "hint": "from the Discord developer portal"},
            ],
            "watch": [
                {"key": "target", "label": "channel or person", "hint": "name or id"},
            ],
        },
        "steps": {
            "token": [
                "Open discord.com/developers/applications",
                "Create a new application, then open its Bot page",
                "Press Reset Token and copy the token",
                "Paste the token below",
                "Use the install link on the Bot page to invite it to your server",
            ],
            "watch": [
                "Invite the bot to your server with the install link",
                "Give it View Channel and Send Messages permissions",
                "Type the channel below",
            ],
        },
    },
    {
        "source": "slack",
        "mode_labels": {
            "token": "Connect bot token",
            "watch": "Watch a channel",
        },
        "label": "Slack",
        "modes": ["token", "watch"],
        "supports_chats": False,
        "chat_fields": ["token"],
        "mode_fields": {
            "token": [
                {"key": "token", "label": "bot token", "hint": "xoxb-..."},
            ],
            "watch": [
                {"key": "target", "label": "channel or person", "hint": "name"},
            ],
        },
        "steps": {
            "token": [
                "Open api.slack.com/apps and create an app from scratch",
                "Under OAuth & Permissions, add the scopes chat:write, channels:history and im:history",
                "Install the app to your workspace",
                "Copy the Bot User OAuth Token, which starts with xoxb",
                "Paste the token below",
            ],
            "watch": [
                "Install the app in your workspace",
                "Invite the app to the channel you want watched",
                "Type the channel below",
            ],
        },
    },
    {
        "source": "gmail",
        "mode_labels": {
            "oauth": "Connect with Google",
        },
        "label": "Gmail",
        "modes": ["oauth"],
        "supports_chats": False,
        "chat_fields": ["token", "client_id", "client_secret", "email"],
        "mode_fields": {
            "oauth": [
                {"key": "token", "label": "refresh token", "hint": "from the Google OAuth consent screen"},
                {"key": "client_id", "label": "client id", "hint": "optional if the backend already has one"},
                {"key": "client_secret", "label": "client secret", "hint": "optional if the backend already has one"},
                {"key": "email", "label": "mailbox", "hint": "the address to read"},
            ],
        },
        "steps": {
            "oauth": [
                "Open console.cloud.google.com and create a project",
                "Enable the Gmail API for that project",
                "Create an OAuth client of type Desktop and copy the client id and client secret",
                "Run the Google OAuth consent flow and copy the refresh token",
                "Paste the refresh token, client id, client secret and mailbox below",
            ],
        },
    },
    {
        "source": "rss",
        "mode_labels": {
            "url": "Add feed url",
        },
        "label": "RSS",
        "modes": ["url"],
        "supports_chats": False,
        "chat_fields": ["target"],
        "mode_fields": {
            "url": [
                {"key": "target", "label": "feed url", "hint": "https://example.com/feed.xml"},
            ],
        },
        "steps": {
            "url": [
                "Find the RSS or Atom feed of the site - it usually ends in /feed, /rss or /feed.xml",
                "Paste the feed address below",
                "Vigil checks it every 15 minutes and tells you when something matters",
            ],
        },
    },
    {
        "source": "x",
        "mode_labels": {
            "public": "Public profile",
            "watch": "Watch a profile",
        },
        "label": "X / Twitter",
        "modes": ["public", "watch"],
        "supports_chats": False,
        "chat_fields": ["target"],
        "mode_fields": {
            "public": [
                {"key": "target", "label": "handle", "hint": "@name or the profile url"},
            ],
            "watch": [
                {"key": "target", "label": "handle", "hint": "@name"},
            ],
        },
        "steps": {
            "public": [
                "Use a public profile handle or the profile url",
                "Paste it below",
                "Vigil reads public posts only - no account and no login needed",
            ],
            "watch": [
                "Use a public profile handle",
                "Paste it below",
                "Vigil tells you when that account posts something important",
            ],
        },
    },
    {
        "source": "instagram",
        "mode_labels": {
            "public": "Public page",
            "watch": "Watch a page",
        },
        "label": "Instagram",
        "modes": ["public", "watch"],
        "supports_chats": False,
        "chat_fields": ["target"],
        "mode_fields": {
            "public": [
                {"key": "target", "label": "handle", "hint": "@name"},
            ],
            "watch": [
                {"key": "target", "label": "handle", "hint": "@name"},
            ],
        },
        "steps": {
            "public": [
                "Use a public Instagram handle",
                "Paste it below",
                "Vigil reads public posts only - private accounts need a linked Instagram account",
            ],
            "watch": [
                "Use a public Instagram handle",
                "Paste it below",
                "Vigil tells you about new posts",
            ],
        },
    },
    {
        "source": "facebook",
        "mode_labels": {
            "public": "Public page",
            "watch": "Watch a page",
        },
        "label": "Facebook",
        "modes": ["public", "watch"],
        "supports_chats": False,
        "chat_fields": ["target"],
        "mode_fields": {
            "public": [
                {"key": "target", "label": "page name", "hint": "name or url"},
            ],
            "watch": [
                {"key": "target", "label": "page name", "hint": "name"},
            ],
        },
        "steps": {
            "public": [
                "Copy the url of the public Facebook page",
                "Paste it below",
                "Vigil reads public posts only - pages that require a login cannot be read",
            ],
            "watch": [
                "Copy the url of the public Facebook page",
                "Paste it below",
                "Vigil tells you about new posts",
            ],
        },
    },
]

JINA_PLATFORMS = {"x": "twitter", "twitter": "twitter", "instagram": "instagram", "facebook": "facebook"}


class ConnectorSendRequest(BaseModel):
    chat: str
    text: str


async def _bridge_status(user_id: int) -> dict[str, Any]:
    try:
        async with httpx.AsyncClient(timeout=6) as client:
            resp = await client.get(
                f"{settings.wa_bridge_url}/status", params={"sid": str(user_id)}
            )
            return resp.json()
    except Exception:
        return {"state": "unreachable", "linked": False}


async def _bridge_post(path: str, user_id: int, payload: dict[str, Any]) -> dict[str, Any]:
    body = {"sid": str(user_id), **payload}
    try:
        async with httpx.AsyncClient(timeout=25) as client:
            resp = await client.post(f"{settings.wa_bridge_url}{path}", json=body)
            data = resp.json()
            if resp.status_code >= 400:
                return {"error": data.get("error") or f"bridge returned {resp.status_code}"}
            return data
    except Exception as exc:
        return {"error": str(exc)}


def _telegram_groups(db: Session, user_id: int) -> list[Group]:
    return (
        db.query(Group)
        .filter(Group.user_id == user_id, Group.source == "telegram")
        .order_by(desc(Group.id))
        .all()
    )


def _match_group(groups: list[Group], needle: str) -> Group | None:
    key = needle.strip().lower()
    if not key:
        return None
    for group in groups:
        if group.external_id == needle or group.name.lower() == key:
            return group
    for group in groups:
        if key in group.name.lower():
            return group
    return None


def _telegram_chats(db: Session, user_id: int) -> list[dict[str, Any]]:
    chats: list[dict[str, Any]] = []
    for group in _telegram_groups(db, user_id):
        last = (
            db.query(Message)
            .filter(Message.group_id == group.id)
            .order_by(desc(Message.timestamp))
            .first()
        )
        count = db.query(Message).filter(Message.group_id == group.id).count()
        chats.append(
            {
                "id": group.external_id or str(group.id),
                "name": group.name,
                "is_group": True,
                "unread": 0,
                "last_message": (last.text[:120] if last else ""),
                "last_timestamp": (last.timestamp.isoformat() if last else None),
                "message_count": count,
            }
        )
    return chats


def _telegram_messages(
    db: Session, user_id: int, chat: str | None, limit: int
) -> list[dict[str, Any]]:
    query = (
        db.query(Message)
        .join(Group, Message.group_id == Group.id)
        .filter(Group.user_id == user_id, Group.source == "telegram")
    )
    groups = _telegram_groups(db, user_id)
    if chat:
        group = _match_group(groups, chat)
        if group is not None:
            query = query.filter(Message.group_id == group.id)
        else:
            return []
    rows = query.order_by(desc(Message.timestamp)).limit(limit).all()
    out: list[dict[str, Any]] = []
    for row in reversed(rows):
        group = db.query(Group).filter(Group.id == row.group_id).first()
        out.append(
            {
                "id": str(row.id),
                "chat": group.external_id if group else "",
                "chat_name": group.name if group else "telegram",
                "sender_name": row.sender,
                "sender_jid": row.sender,
                "text": row.text,
                "timestamp": row.timestamp.isoformat(),
                "from_me": False,
                "is_group": True,
                "source": "telegram",
            }
        )
    return out


def _source_state(
    source: str,
    user: User,
    db: Session,
    whatsapp: dict[str, Any],
    telegram_groups: list[Group],
    telegram_chats: list[dict[str, Any]],
) -> dict[str, Any]:
    """Real state for one source, taken from the live watchers and the row."""
    from backend.routers import sources as sources_mod

    spec = next((s for s in SOURCE_SPECS if s["source"] == source), None)
    linked = False
    state = "not_linked"
    detail = ""
    mode = ""
    chat_count = 0

    if source == "whatsapp":
        linked = bool(whatsapp.get("linked"))
        state = whatsapp.get("state") or ("linked" if linked else "unreachable")
        detail = whatsapp.get("phone_number") or ""
        mode = "baileys"
        chat_count = whatsapp.get("chats") or 0
        if not linked and user.whatsapp_access_token:
            linked = True
            state = "linked"
            mode = "cloud_api"
    elif source == "telegram":
        entry = sources_mod.user_telegram_watchers.get(user.id) or {}
        linked = bool(user.telegram_bot_token) and bool(entry.get("running"))
        state = "linked" if linked else ("configured" if user.telegram_bot_token else "not_linked")
        bot = entry.get("username") or VIGIL_TELEGRAM_BOT
        detail = f"@{bot} - add it to a group to start monitoring"
        mode = "bot"
        chat_count = len(telegram_chats)
    elif source == "discord":
        entry = sources_mod.user_discord_watchers.get(user.id) or {}
        linked = bool(entry.get("running"))
        state = "linked" if linked else "not_linked"
        detail = entry.get("username") or ""
        mode = "bot"
    elif source == "slack":
        entry = sources_mod.user_slack_watchers.get(user.id) or {}
        linked = bool(entry.get("running"))
        state = "linked" if linked else "not_linked"
        detail = entry.get("team") or ""
        mode = "bot"
    elif source == "gmail":
        linked = bool(user.gmail_refresh_token or user.gmail_access_token)
        state = "linked" if linked else "not_linked"
        detail = user.gmail_user_email or ""
        mode = "oauth"
    elif source == "rss":
        entry = sources_mod.user_rss_watchers.get(user.id) or {}
        linked = bool(entry.get("running"))
        state = "linked" if linked else "not_linked"
        detail = ", ".join(entry.get("urls") or [])
        mode = "feed"
    else:
        platform = JINA_PLATFORMS.get(source, source)
        profiles = sources_mod.user_jina_profiles.get(user.id) or {}
        handles = profiles.get(platform) or []
        linked = bool(handles)
        state = "linked" if linked else "not_linked"
        detail = ", ".join(handles)
        mode = "public"

    targets = (
        db.query(MonitorTarget)
        .filter(MonitorTarget.user_id == user.id, MonitorTarget.source == source)
        .count()
    )
    return {
        "source": source,
        "label": (spec or {}).get("label", CONNECTOR_LABELS.get(source, source)),
        "linked": linked,
        "state": state,
        "mode": mode,
        "detail": detail,
        "chat_count": chat_count,
        "supports_chats": bool((spec or {}).get("supports_chats")),
        "modes": list((spec or {}).get("modes") or []),
        "chat_fields": list((spec or {}).get("chat_fields") or []),
        "mode_fields": dict((spec or {}).get("mode_fields") or {}),
        "mode_labels": dict((spec or {}).get("mode_labels") or {}),
        "steps": dict((spec or {}).get("steps") or {}),
        "bot_username": (spec or {}).get("bot_username") or "",
        "bot_url": (spec or {}).get("bot_url") or "",
        "targets": targets,
    }


@router.get("")
async def list_connectors(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    whatsapp = await _bridge_status(current_user.id)
    telegram_groups = _telegram_groups(db, current_user.id)
    telegram_chats = _telegram_chats(db, current_user.id)
    connectors = [
        _source_state(spec["source"], current_user, db, whatsapp, telegram_groups, telegram_chats)
        for spec in SOURCE_SPECS
    ]
    connectors.extend(_integration_states(db, current_user))
    return {
        "connectors": connectors,
        "telegram_groups": len(telegram_groups),
    }


def _integration_states(db: Session, user: User) -> list[dict[str, Any]]:
    """Agent servers and API integrations, with the state the backend knows."""
    from backend.integrations.catalog import registry
    from backend.integrations.models import IntegrationConnection

    rows = {
        row.connector_id: row
        for row in db.query(IntegrationConnection)
        .filter(IntegrationConnection.user_id == user.id)
        .all()
    }
    out: list[dict[str, Any]] = []
    for connector in registry.all():
        row = rows.get(connector.id)
        linked = bool(row and row.status == "active")
        detail = ""
        if row is not None:
            detail = row.health_detail or row.health or ""
        out.append(
            {
                "source": connector.id,
                "label": connector.name,
                "linked": linked,
                "state": "linked" if linked else (row.status if row else "not_linked"),
                "mode": connector.category,
                "detail": detail,
                "chat_count": 0,
                "supports_chats": False,
                "modes": ["integration"],
                "chat_fields": [],
                "targets": 0,
                "kind": "integration",
                "auth_fields": list(connector.auth_fields.keys()),
                "config_fields": dict(connector.config_fields),
                "description": connector.description,
            }
        )
    return out


class ConnectorConnectRequest(BaseModel):
    mode: str = ""
    token: str = ""
    target: str = ""
    phone: str = ""
    client_id: str = ""
    client_secret: str = ""
    email: str = ""
    pairing_code: str = ""
    verify_token: str = ""
    label: str = ""


@router.post("/{source}/connect")
async def connector_connect(
    source: str,
    body: ConnectorConnectRequest,
    request: Request,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """One entry point for every source. The phone posts the same shape for
    WhatsApp, Telegram, Discord, Slack, Gmail, RSS and the public profiles."""
    from backend.routers import sources as sources_mod
    from backend.routers.targets import AddTargetRequest, add_target

    key = source.strip().lower()
    spec = next((s for s in SOURCE_SPECS if s["source"] == key), None)
    if spec is None:
        raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")
    mode = (body.mode or spec["modes"][0]).strip().lower()
    token = body.token.strip()
    target = body.target.strip()

    if key == "whatsapp":
        if mode == "device":
            result = await sources_mod.whatsapp_baileys_connect(
                sources_mod.BaileysConnectRequest(pairing_code=body.pairing_code.strip()),
                request,
                current_user,
            )
            return {"connected": bool(result.get("connected")), "source": key, **result}
        if mode == "api":
            if not token or not body.phone:
                raise HTTPException(status_code=400, detail="Cloud API needs an access token and phone number id")
            result = await sources_mod.whatsapp_connect(
                sources_mod.WhatsAppConnectRequest(
                    access_token=token,
                    phone_number_id=body.phone.strip(),
                    verify_token=body.verify_token.strip(),
                ),
                db,
                current_user,
            )
            return {"connected": True, "source": key, **result}
        raise HTTPException(status_code=400, detail="Unsupported WhatsApp mode")

    if key == "telegram":
        if mode == "token":
            result = await sources_mod.connect_telegram_user(
                sources_mod.TelegramUserConnectRequest(token=token), db, current_user
            )
            return {"connected": True, "source": key, **result}
        if mode == "watch":
            return _watch_target(add_target, db, current_user, key, target, body.label)
        raise HTTPException(status_code=400, detail="Unsupported Telegram mode")

    if key == "discord":
        if mode == "token":
            result = await sources_mod.connect_discord(
                sources_mod.DiscordConnectRequest(token=token), current_user
            )
            return {"connected": True, "source": key, **result}
        if mode == "watch":
            return _watch_target(add_target, db, current_user, key, target, body.label)
        raise HTTPException(status_code=400, detail="Unsupported Discord mode")

    if key == "slack":
        if mode == "token":
            result = await sources_mod.connect_slack(
                sources_mod.DiscordConnectRequest(token=token), current_user
            )
            return {"connected": True, "source": key, **result}
        if mode == "watch":
            return _watch_target(add_target, db, current_user, key, target, body.label)
        raise HTTPException(status_code=400, detail="Unsupported Slack mode")

    if key == "gmail":
        result = await sources_mod.connect_gmail(
            sources_mod.GmailConnectRequest(
                refresh_token=token,
                access_token=token,
                client_id=body.client_id.strip(),
                client_secret=body.client_secret.strip(),
                user_email=body.email.strip(),
            ),
            db,
            current_user,
        )
        return {"connected": True, "source": key, **result}

    if key == "rss":
        result = await sources_mod.connect_rss(
            sources_mod.RssConnectRequest(url=target), current_user
        )
        return {"connected": True, "source": key, **result}

    platform = JINA_PLATFORMS.get(key, key)
    result = await sources_mod.connect_jina(
        sources_mod.JinaConnectRequest(platform=platform, handle=target), current_user
    )
    return {"connected": True, "source": key, **result}


def _watch_target(
    add_target,
    db: Session,
    user: User,
    source: str,
    target: str,
    label: str = "",
) -> dict[str, Any]:
    if not target:
        raise HTTPException(status_code=400, detail="A watch target is required")
    clean_source = "twitter" if source == "x" else source
    try:
        created = add_target(
            AddTargetRequest(
                source=clean_source,
                target_type="profile",
                target_id=target,
                label=label or target,
            ),
            db,
            user,
        )
    except HTTPException as exc:
        if exc.status_code == 409:
            return {"connected": True, "source": source, "target": target, "detail": "already watched"}
        raise
    return {"connected": True, "source": source, **created}


@router.post("/{source}/disconnect")
async def connector_disconnect(
    source: str,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from backend.routers import sources as sources_mod

    key = source.strip().lower()
    if key not in {spec["source"] for spec in SOURCE_SPECS}:
        raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")
    if key == "telegram":
        await sources_mod.disconnect_telegram_user(db, current_user)
    elif key == "discord":
        await sources_mod.disconnect_discord(current_user)
    elif key == "slack":
        await sources_mod.disconnect_slack(current_user)
    elif key == "gmail":
        await sources_mod.disconnect_gmail(db, current_user)
    elif key == "rss":
        await sources_mod.disconnect_rss(current_user)
    else:
        platform = JINA_PLATFORMS.get(key, key)
        profiles = sources_mod.user_jina_profiles.get(current_user.id) or {}
        for handle in list(profiles.get(platform) or []):
            await sources_mod.disconnect_jina(
                sources_mod.JinaDisconnectRequest(platform=platform, handle=handle),
                current_user,
            )
    return {"connected": False, "source": key}


@router.get("/{source}/chats")
async def connector_chats(
    source: str,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    key = source.strip().lower()
    if key == "whatsapp":
        data = await _bridge_post("/chats", current_user.id, {})
        return {"chats": data.get("chats") or [], "error": data.get("error")}
    if key == "telegram":
        return {"chats": _telegram_chats(db, current_user.id), "error": None}
    raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")


@router.get("/{source}/messages")
async def connector_messages(
    source: str,
    chat: str | None = None,
    limit: int = Query(default=25, ge=1, le=200),
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    key = source.strip().lower()
    if key == "whatsapp":
        data = await _bridge_post(
            "/messages", current_user.id, {"chat": chat, "limit": limit}
        )
        return {"messages": data.get("messages") or [], "error": data.get("error")}
    if key == "telegram":
        return {
            "messages": _telegram_messages(db, current_user.id, chat, limit),
            "error": None,
        }
    raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")


@router.post("/{source}/send")
async def connector_send(
    source: str,
    body: ConnectorSendRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    key = source.strip().lower()
    text = body.text.strip()
    if not text:
        raise HTTPException(status_code=400, detail="Message text is required")
    if not body.chat.strip():
        raise HTTPException(status_code=400, detail="Chat is required")

    if key == "whatsapp":
        data = await _bridge_post(
            "/send", current_user.id, {"to": body.chat.strip(), "text": text}
        )
        if data.get("error"):
            raise HTTPException(status_code=502, detail=data["error"])
        return {"ok": True, "source": "whatsapp", "chat": data.get("to") or body.chat}

    if key == "telegram":
        if not current_user.telegram_bot_token:
            raise HTTPException(status_code=409, detail="Telegram is not connected")
        groups = _telegram_groups(db, current_user.id)
        group = _match_group(groups, body.chat)
        chat_id = None
        if group is not None:
            chat_id = group.external_id or str(group.id)
        elif body.chat.strip().lstrip("-").isdigit():
            chat_id = body.chat.strip()
        if not chat_id:
            raise HTTPException(status_code=404, detail=f"Unknown chat: {body.chat}")
        from backend.dispatcher.telegram import TelegramDispatcher

        dispatcher = TelegramDispatcher(
            bot_token=current_user.telegram_bot_token,
            chat_id=chat_id,
        )
        sent = await dispatcher.send_text(text)
        if not sent:
            raise HTTPException(status_code=502, detail="Telegram send failed")
        return {"ok": True, "source": "telegram", "chat": chat_id}

    raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")


@router.get("/{source}/resolve")
async def connector_resolve(
    source: str,
    chat: str = Query(default=""),
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    key = source.strip().lower()
    needle = chat.strip()
    if not needle:
        return {"resolved": None, "name": None}
    if key == "whatsapp":
        data = await _bridge_post("/resolve", current_user.id, {"to": needle})
        return {"resolved": data.get("resolved"), "name": data.get("name")}
    if key == "telegram":
        groups = _telegram_groups(db, current_user.id)
        group = _match_group(groups, needle)
        if group is None:
            return {"resolved": None, "name": None}
        return {"resolved": group.external_id or str(group.id), "name": group.name}
    raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")


@router.post("/{source}/read")
async def connector_read(
    source: str,
    chat: str = Query(default=""),
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    key = source.strip().lower()
    if key == "whatsapp":
        data = await _bridge_post("/read", current_user.id, {"chat": chat or None})
        return {"ok": not bool(data.get("error")), "error": data.get("error")}
    if key == "telegram":
        groups = _telegram_groups(db, current_user.id)
        group = _match_group(groups, chat) if chat else None
        if group is not None:
            db.query(Message).filter(Message.group_id == group.id).update(
                {"is_read": True}
            )
            db.commit()
        return {"ok": True, "error": None}
    raise HTTPException(status_code=404, detail=f"Unknown connector: {source}")
