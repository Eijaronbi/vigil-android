import time
from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel
from sqlalchemy.orm import Session

from backend.config import settings
from backend.database import SessionLocal, get_db
from backend.integrations.models import IntegrationConnection
from backend.models import User
from backend.routers.auth import get_current_user as auth_get_current_user

get_current_user = auth_get_current_user

router = APIRouter(prefix="/api/sources", tags=["sources"])

TELEGRAM_BOT_INFO: dict | None = None
_TG_WATCHER = None
_DISCORD_WATCHER = None
_DISCORD_BOT_INFO: dict | None = None
_JINA_WATCHER = None
_PROFILE_HANDLES: dict = {}
_WHATSAPP_CONNECTED = False
_WHATSAPP_WEB_LAST_SEEN = 0.0
_WHATSAPP_LAST_SEEN_BY_USER: dict[int, float] = {}

user_telegram_watchers: dict[int, dict] = {}
# Per-user Discord watcher registry (mirrors user_telegram_watchers pattern).
user_discord_watchers: dict[int, dict] = {}
# Per-user Jina/social profile registry: {user_id: {platform: [handle, ...]}}
user_jina_profiles: dict[int, dict] = {}
# Per-user WhatsApp Baileys device-session registry (Node sidecar): {user_id: state}
user_baileys_sessions: dict[int, dict] = {}
# Per-user Gmail watcher registry: {user_id: {watcher, running, email}}
user_gmail_watchers: dict[int, dict] = {}
# Per-user RSS watcher registry: {user_id: {watcher, running, urls}}
user_rss_watchers: dict[int, dict] = {}
# Per-user Slack watcher registry: {user_id: {watcher, running, team}}
user_slack_watchers: dict[int, dict] = {}


def set_whatsapp_connected(value: bool):
    global _WHATSAPP_CONNECTED
    _WHATSAPP_CONNECTED = value


def whatsapp_web_active() -> bool:
    return (time.time() - _WHATSAPP_WEB_LAST_SEEN) < 600


class TelegramConnectRequest(BaseModel):
    token: str


class TelegramUserConnectRequest(BaseModel):
    token: str


class DiscordConnectRequest(BaseModel):
    token: str


class GmailConnectRequest(BaseModel):
    # A Google OAuth refresh token from the user's own Google Cloud OAuth client.
    refresh_token: str = ""
    access_token: str = ""
    client_id: str = ""
    client_secret: str = ""
    user_email: str = ""


class RssConnectRequest(BaseModel):
    url: str


class JinaConnectRequest(BaseModel):
    platform: str
    handle: str


class JinaDisconnectRequest(BaseModel):
    platform: str
    handle: str


def _coerce_timestamp(value):
    """Normalize a timestamp value (datetime, ISO string, or epoch) to datetime."""
    if value is None:
        return None
    if isinstance(value, datetime):
        return value
    if isinstance(value, (int, float)):
        try:
            return datetime.fromtimestamp(float(value))
        except Exception:
            return None
    if isinstance(value, str):
        for fmt in (
            "%Y-%m-%dT%H:%M:%S.%fZ",
            "%Y-%m-%dT%H:%M:%SZ",
            "%Y-%m-%dT%H:%M:%S.%f%z",
            "%Y-%m-%dT%H:%M:%S%z",
            "%a, %d %b %Y %H:%M:%S %z",
            "%a, %d %b %Y %H:%M:%S GMT",
        ):
            try:
                return datetime.strptime(value, fmt)
            except ValueError:
                continue
        try:
            return datetime.fromisoformat(value.replace("Z", "+00:00"))
        except Exception:
            return None
    return None


async def _save_and_broadcast(msg: dict, user_id: int = 1):
    uid = msg.get("user_id", user_id)
    db = SessionLocal()
    try:
        from backend.models import Group, Message
        from backend.schemas import MessageIn
        ext_id = str(msg.get("group_external_id", "")) or msg.get("group_name", "unknown")
        group = (
            db.query(Group)
            .filter(
                Group.user_id == uid,
                Group.source == msg["source"],
                Group.external_id == ext_id,
            )
            .first()
        )
        if not group:
            group = Group(
                source=msg["source"],
                name=msg.get("group_name", "Unknown"),
                external_id=ext_id,
                user_id=uid,
            )
            db.add(group)
            db.commit()
            db.refresh(group)

        # Deduplication: skip messages that are identical to one received within
        # the last 30 seconds for the same group. Prevents double-storage when
        # watchers fire multiple times for the same message.
        dedup_cutoff = datetime.now() - timedelta(seconds=30)
        duplicate = db.query(Message).filter(
            Message.group_id == group.id,
            Message.source == msg["source"],
            Message.sender == msg.get("sender", "Unknown"),
            Message.text == msg.get("text", ""),
            Message.timestamp >= dedup_cutoff,
        ).first()
        if duplicate:
            return

        db_msg = Message(
            group_id=group.id,
            source=msg["source"],
            sender=msg.get("sender", "Unknown"),
            text=msg.get("text", ""),
            timestamp=_coerce_timestamp(msg.get("timestamp")) or datetime.now(),
        )
        db.add(db_msg)
        db.commit()
        db.refresh(db_msg)

        from backend.classifier.classification_service import classify_message
        message_in = MessageIn(
            source=msg["source"],
            group_name=msg.get("group_name", ""),
            sender=msg.get("sender", ""),
            text=msg.get("text", ""),
        )
        await classify_message(db, db_msg, message_in)
        db.refresh(db_msg)
        importance = db_msg.importance_score
    except Exception:
        db.rollback()
        importance = None
    finally:
        db.close()

    try:
        from backend.websocket_manager import ws_manager
        await ws_manager.broadcast({
            "type": "alert",
            "source": msg.get("source"),
            "sender": msg.get("sender"),
            "group_name": msg.get("group_name"),
            "text": msg.get("text"),
            "importance": importance,
        }, uid)
    except Exception:
        pass
    try:
        from backend.routers.webhooks import dispatch_to_webhooks
        webhook_db = SessionLocal()
        try:
            await dispatch_to_webhooks(
                db=webhook_db,
                event="new_message",
                source=msg.get("source", "unknown"),
                text=msg.get("text", ""),
                sender=msg.get("sender", "Unknown"),
                importance=importance or msg.get("importance", 5),
                group=msg.get("group_name", ""),
                user_id=uid,
            )
        finally:
            webhook_db.close()
    except Exception:
        pass
    try:
        from backend.routers.expected_messages import check_expected_messages
        db = SessionLocal()
        try:
            uid = msg.get("user_id", user_id)
            matches = check_expected_messages(db, uid, msg.get("source", ""), msg.get("sender", ""), msg.get("text", ""))
            if matches:
                from backend.websocket_manager import ws_manager
                await ws_manager.broadcast({
                    "type": "expected_alert",
                    "source": msg.get("source"),
                    "sender": msg.get("sender"),
                    "group_name": msg.get("group_name"),
                    "text": msg.get("text"),
                    "matches": [{"contact": m.contact, "note": m.note} for m in matches],
                }, uid)
        finally:
            db.close()
    except Exception:
        pass


async def _tg_callback(msg: dict):
    await _save_and_broadcast(msg)


async def _discord_callback(msg: dict):
    await _save_and_broadcast(msg)


async def _jina_callback(msg: dict):
    await _save_and_broadcast(msg)


@router.get("")
def list_sources(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from backend.models import Group

    def group_count(source: str) -> int:
        return db.query(Group).filter(
            Group.user_id == current_user.id,
            Group.source == source,
        ).count()

    telegram_groups = group_count("telegram")
    discord_groups = group_count("discord")
    telegram_entry = user_telegram_watchers.get(current_user.id)
    whatsapp_configured = bool(
        current_user.whatsapp_access_token and current_user.whatsapp_phone_number_id
    )
    whatsapp_last_seen = _WHATSAPP_LAST_SEEN_BY_USER.get(current_user.id)
    whatsapp_active = bool(
        whatsapp_last_seen and time.time() - whatsapp_last_seen < 600
    )
    integration_rows = {
        row.connector_id: row
        for row in db.query(IntegrationConnection)
        .filter(
            IntegrationConnection.user_id == current_user.id,
            IntegrationConnection.status == "active",
        )
        .all()
    }

    return {
        "sources": [
            {
                "id": "telegram",
                "name": "Telegram",
                "connected": bool(telegram_entry and telegram_entry.get("running")),
                "bot_username": telegram_entry.get("username") if telegram_entry else None,
                "group_count": telegram_groups,
            },
            {
                "id": "discord",
                "name": "Discord",
                "connected": bool(
                    user_discord_watchers.get(current_user.id, {}).get("running")
                ),
                "bot_username": user_discord_watchers.get(current_user.id, {}).get("username"),
                "group_count": discord_groups,
            },
            {
                "id": "twitter",
                "name": "Twitter / X",
                "connected": len(
                    user_jina_profiles.get(current_user.id, {}).get("twitter", [])
                ) > 0,
                "profile_count": len(
                    user_jina_profiles.get(current_user.id, {}).get("twitter", [])
                ),
            },
            {
                "id": "facebook",
                "name": "Facebook",
                "connected": len(
                    user_jina_profiles.get(current_user.id, {}).get("facebook", [])
                ) > 0,
                "profile_count": len(
                    user_jina_profiles.get(current_user.id, {}).get("facebook", [])
                ),
            },
            {
                "id": "gmail",
                "name": "Gmail",
                "connected": bool(
                    current_user.gmail_refresh_token or current_user.gmail_access_token),
                "configured": bool(
                    current_user.gmail_refresh_token or current_user.gmail_access_token),
                "status": "connected" if (current_user.gmail_refresh_token or current_user.gmail_access_token) else "not_configured",
                "email": current_user.gmail_user_email,
            },
            {
                "id": "whatsapp",
                "name": "WhatsApp",
                "connected": whatsapp_active,
                "configured": whatsapp_configured,
                "status": "active" if whatsapp_active else "configured" if whatsapp_configured else "disconnected",
                "connected_via": "cloud_api" if whatsapp_configured else None,
                "mode": "baileys" if current_user.id in user_baileys_sessions else None,
            },
            {
                "id": "rss",
                "name": "RSS",
                "connected": bool(user_rss_watchers.get(current_user.id, {}).get("running")),
                "configured": bool(user_rss_watchers.get(current_user.id, {}).get("running")),
                "status": "connected" if user_rss_watchers.get(current_user.id, {}).get("running") else "not_configured",
                "urls": user_rss_watchers.get(current_user.id, {}).get("urls", []),
            },
            {
                "id": "slack",
                "name": "Slack",
                "connected": bool(user_slack_watchers.get(current_user.id, {}).get("running")),
                "configured": bool(user_slack_watchers.get(current_user.id, {}).get("running")),
                "status": "connected" if user_slack_watchers.get(current_user.id, {}).get("running") else "not_configured",
                "team": user_slack_watchers.get(current_user.id, {}).get("team"),
            },
            *[
                {
                    "id": connector_id,
                    "name": name,
                    "connected": connector_id in integration_rows,
                    "configured": connector_id in integration_rows,
                    "status": (
                        integration_rows[connector_id].health
                        if connector_id in integration_rows
                        else "not_configured"
                    ),
                    "description": description,
                }
                for connector_id, name, description in (
                    ("openai", "OpenAI", "Model provider and API connector."),
                    ("n8n", "n8n", "Inspect, activate and trigger workflows."),
                    ("openclaw", "OpenClaw", "OpenClaw automation workflows."),
                    ("github", "GitHub", "Repos, issues, PRs and Actions."),
                    ("generic_http", "Custom API", "Allowlisted HTTP endpoints."),
                )
            ],
        ]
    }


@router.post("/telegram/connect")
async def connect_telegram(
    body: TelegramConnectRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return await connect_telegram_user(
        TelegramUserConnectRequest(token=body.token), db, current_user
    )


@router.post("/telegram/disconnect")
async def disconnect_telegram(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    return await disconnect_telegram_user(db, current_user)


@router.get("/telegram/info")
def telegram_info(current_user: User = Depends(get_current_user)):
    entry = user_telegram_watchers.get(current_user.id)
    if not entry or not entry.get("running"):
        return {"connected": False, "token_stored": bool(current_user.telegram_bot_token)}
    return {
        "connected": True,
        "bot_username": entry.get("username"),
    }


@router.get("/telegram/groups")
def telegram_groups(current_user: User = Depends(get_current_user)):
    from backend.models import Group

    db = SessionLocal()
    try:
        groups = (
            db.query(Group)
            .filter(
                Group.user_id == current_user.id,
                Group.source == "telegram",
            )
            .order_by(Group.name)
            .all()
        )
        return [
            {"id": g.id, "name": g.name, "external_id": g.external_id, "enabled": g.enabled, "reply_enabled": g.reply_enabled}
            for g in groups
        ]
    finally:
        db.close()


@router.post("/telegram/groups/{group_id}/reply-toggle")
def telegram_toggle_reply(
    group_id: int,
    current_user: User = Depends(get_current_user),
):
    from backend.models import Group
    db = SessionLocal()
    try:
        group = db.query(Group).filter(
            Group.id == group_id,
            Group.user_id == current_user.id,
            Group.source == "telegram",
        ).first()
        if not group:
            raise HTTPException(status_code=404, detail="Group not found")
        group.reply_enabled = not group.reply_enabled
        db.commit()
        return {"ok": True, "reply_enabled": group.reply_enabled}
    finally:
        db.close()


@router.post("/telegram/sync-groups")
async def telegram_sync_groups(
    current_user: User = Depends(get_current_user),
):
    entry = user_telegram_watchers.get(current_user.id)
    watcher = entry.get("watcher") if entry else None
    if not watcher:
        return {"ok": False, "error": "Telegram bot not connected"}
    try:
        updates = await watcher.fetch_updates()
        new_count = 0
        from backend.models import Group
        from backend.database import SessionLocal

        db = SessionLocal()
        try:
            for update in updates:
                msg = update.get("message", {})
                chat = msg.get("chat", {})
                chat_id = str(chat.get("id"))
                title = chat.get("title") or chat.get("first_name", "Unknown")
                existing = db.query(Group).filter(
                    Group.user_id == current_user.id,
                    Group.source == "telegram",
                    Group.external_id == chat_id,
                ).first()
                if not existing:
                    group = Group(
                        source="telegram",
                        name=title,
                        external_id=chat_id,
                        user_id=current_user.id,
                    )
                    db.add(group)
                    new_count += 1
            db.commit()
        finally:
            db.close()
        return {"ok": True, "new_groups": new_count, "total": len(updates)}
    except Exception as e:
        return {"ok": False, "error": str(e)}


@router.post("/telegram/connect-user")
async def connect_telegram_user(
    body: TelegramUserConnectRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    result = await _verify_token(body.token)
    if not result:
        raise HTTPException(status_code=400, detail="Invalid token or bot not found")

    current_user.telegram_bot_token = body.token
    db.commit()

    global user_telegram_watchers
    existing = user_telegram_watchers.get(current_user.id)
    if existing and existing.get("watcher"):
        try:
            await existing["watcher"].stop()
        except Exception:
            pass

    from backend.watchers.telegram_watcher import TelegramWatcher
    async def _user_cb(uid: int):
        async def cb(msg: dict):
            msg["user_id"] = uid
            await _save_and_broadcast(msg, uid)
        return cb

    global _TG_WATCHER, TELEGRAM_BOT_INFO
    watcher = TelegramWatcher(body.token)
    watcher.set_message_callback(await _user_cb(current_user.id))
    watcher.set_reply_handler(_tg_reply_handler)
    await watcher.start()
    user_telegram_watchers[current_user.id] = {
        "watcher": watcher,
        "running": True,
        "username": result.get("username"),
    }
    return {"connected": True, "bot_username": result["username"]}


@router.post("/telegram/disconnect-user")
async def disconnect_telegram_user(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    global user_telegram_watchers
    entry = user_telegram_watchers.pop(current_user.id, None)
    if entry and entry.get("watcher"):
        try:
            await entry["watcher"].stop()
        except Exception:
            pass
    current_user.telegram_bot_token = None
    db.commit()
    return {"connected": False}


@router.post("/telegram/sync-groups-user")
async def telegram_sync_groups_user(
    current_user: User = Depends(get_current_user),
):
    entry = user_telegram_watchers.get(current_user.id)
    if not entry or not entry.get("running"):
        return {"ok": False, "error": "Telegram bot not connected for this user"}
    watcher = entry["watcher"]
    try:
        updates = await watcher.fetch_updates() if hasattr(watcher, 'fetch_updates') else []
        new_count = 0
        from backend.models import Group, Message
        from backend.database import SessionLocal
        db = SessionLocal()
        try:
            for update in updates:
                msg = update.get("message", {})
                chat = msg.get("chat", {})
                chat_id = str(chat.get("id"))
                title = chat.get("title") or chat.get("first_name", "Unknown")
                existing = db.query(Group).filter(
                    Group.user_id == current_user.id,
                    Group.source == "telegram",
                    Group.external_id == chat_id,
                ).first()
                if not existing:
                    group = Group(
                        source="telegram",
                        name=title,
                        external_id=chat_id,
                        user_id=current_user.id,
                    )
                    db.add(group)
                    db.commit()
                    db.refresh(group)
                    new_count += 1
                text = msg.get("text", "")
                if text and existing:
                    ts = msg.get("date")
                    from datetime import datetime
                    if ts:
                        ts = datetime.fromtimestamp(ts)
                    db_msg = Message(
                        group_id=existing.id,
                        source="telegram",
                        sender=msg.get("from", {}).get("username") if msg.get("from") else None,
                        text=text,
                        timestamp=ts,
                    )
                    db.add(db_msg)
            db.commit()
        finally:
            db.close()
        return {"ok": True, "new_groups": new_count}
    except Exception as e:
        return {"ok": False, "error": str(e)}


@router.get("/telegram/status-user")
def telegram_status_user(current_user: User = Depends(get_current_user)):
    entry = user_telegram_watchers.get(current_user.id)
    if entry and entry.get("running"):
        return {"connected": True, "bot_username": entry.get("username")}
    if current_user.telegram_bot_token:
        return {"connected": False, "token_stored": True}
    return {"connected": False, "token_stored": False}


DISCORD_BOT_TOKEN_STORED: str = ""


@router.post("/discord/connect")
async def connect_discord(
    body: DiscordConnectRequest,
    current_user: User = Depends(get_current_user),
):
    # Stop any existing watcher for this user before starting a new one.
    existing = user_discord_watchers.get(current_user.id)
    if existing and existing.get("watcher"):
        try:
            await existing["watcher"].stop()
        except Exception:
            pass

    from backend.watchers.discord_watcher import DiscordWatcher

    async def _user_discord_cb(msg: dict):
        msg["user_id"] = current_user.id
        await _save_and_broadcast(msg, current_user.id)

    watcher = DiscordWatcher(body.token)
    watcher.set_callback(_user_discord_cb)
    try:
        await watcher.start()
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Discord connection failed: {e}")
    user_discord_watchers[current_user.id] = {
        "watcher": watcher,
        "running": True,
        "username": watcher.username or "connected",
    }
    return {"connected": True, "bot_username": watcher.username}


@router.post("/discord/disconnect")
async def disconnect_discord(
    current_user: User = Depends(get_current_user),
):
    entry = user_discord_watchers.pop(current_user.id, None)
    if entry and entry.get("watcher"):
        try:
            await entry["watcher"].stop()
        except Exception:
            pass
    return {"connected": False}


@router.get("/discord/info")
def discord_info(current_user: User = Depends(get_current_user)):
    entry = user_discord_watchers.get(current_user.id)
    if not entry or not entry.get("running"):
        return {"connected": False}
    watcher = entry.get("watcher")
    servers = getattr(watcher, "_servers", []) if watcher else []
    return {"connected": True, "bot_username": entry.get("username"), "servers": servers}


@router.post("/gmail/connect")
async def connect_gmail(
    body: GmailConnectRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    from backend.watchers.gmail_watcher import GmailWatcher

    if body.client_id:
        current_user.gmail_access_token = body.access_token or None
        current_user.gmail_refresh_token = body.refresh_token or None
        current_user.gmail_user_email = body.user_email or None
        current_user.gmail_oauth_client_id = body.client_id or None
        current_user.gmail_oauth_client_secret = body.client_secret or None
        db.commit()

    if not (current_user.gmail_refresh_token or current_user.gmail_access_token):
        raise HTTPException(status_code=400, detail="No Gmail credentials provided")

    # Stop any existing watcher for this user before starting a new one.
    existing = user_gmail_watchers.get(current_user.id)
    if existing and existing.get("watcher"):
        try:
            await existing["watcher"].stop()
        except Exception:
            pass

    # Per-user Gmail watcher registry: the watcher is lazily built on first poll
    # so a live OAuth refresh is always used (tokens are read from the DB row).
    async def _user_gmail_cb(msg: dict):
        msg["user_id"] = current_user.id
        await _save_and_broadcast(msg, current_user.id)

    watcher = GmailWatcher(
        client_id=body.client_id or current_user.gmail_oauth_client_id or "",
        client_secret=body.client_secret or current_user.gmail_oauth_client_secret or "",
        refresh_token=current_user.gmail_refresh_token or "",
        on_message=_user_gmail_cb,
        get_creds=lambda: (
            current_user.gmail_access_token,
            current_user.gmail_refresh_token,
        ),
    )
    user_gmail_watchers[current_user.id] = {
        "watcher": watcher,
        "running": True,
        "email": current_user.gmail_user_email or "connected",
    }
    return {
        "connected": True,
        "email": current_user.gmail_user_email,
    }


@router.post("/gmail/disconnect")
async def disconnect_gmail(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    entry = user_gmail_watchers.pop(current_user.id, None)
    if entry and entry.get("watcher"):
        try:
            await entry["watcher"].stop()
        except Exception:
            pass
    current_user.gmail_access_token = None
    current_user.gmail_refresh_token = None
    current_user.gmail_user_email = None
    db.commit()
    return {"connected": False}


@router.get("/gmail/info")
def gmail_info(current_user: User = Depends(get_current_user)):
    entry = user_gmail_watchers.get(current_user.id)
    return {
        "connected": bool(entry and entry.get("running")),
        "email": entry.get("email") if entry else current_user.gmail_user_email,
    }


@router.post("/rss/connect")
async def connect_rss(
    body: RssConnectRequest,
    current_user: User = Depends(get_current_user),
):
    from backend.watchers.rss_watcher import RssWatcher

    url = body.url.strip()
    if not url.startswith(("http://", "https://")):
        raise HTTPException(status_code=400, detail="Invalid feed URL")

    existing = user_rss_watchers.get(current_user.id)
    if existing and existing.get("watcher"):
        try:
            await existing["watcher"].stop()
        except Exception:
            pass

    async def _cb(msg: dict):
        msg["user_id"] = current_user.id
        await _save_and_broadcast(msg, current_user.id)

    watcher = RssWatcher(urls=[url], on_item=_cb)
    await watcher.start()
    user_rss_watchers[current_user.id] = {
        "watcher": watcher,
        "running": True,
        "urls": [url],
    }
    return {"connected": True, "url": url}


@router.post("/rss/disconnect")
async def disconnect_rss(current_user: User = Depends(get_current_user)):
    entry = user_rss_watchers.pop(current_user.id, None)
    if entry and entry.get("watcher"):
        try:
            await entry["watcher"].stop()
        except Exception:
            pass
    return {"connected": False}


@router.get("/rss/info")
def rss_info(current_user: User = Depends(get_current_user)):
    entry = user_rss_watchers.get(current_user.id)
    return {
        "connected": bool(entry and entry.get("running")),
        "urls": entry.get("urls", []) if entry else [],
    }


@router.post("/slack/connect")
async def connect_slack(
    body: DiscordConnectRequest,
    current_user: User = Depends(get_current_user),
):
    from backend.watchers.slack_watcher import SlackWatcher

    existing = user_slack_watchers.get(current_user.id)
    if existing and existing.get("watcher"):
        try:
            await existing["watcher"].stop()
        except Exception:
            pass

    async def _cb(msg: dict):
        msg["user_id"] = current_user.id
        await _save_and_broadcast(msg, current_user.id)

    watcher = SlackWatcher(body.token, on_message=_cb)
    try:
        await watcher.start()
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Slack connection failed: {e}")
    user_slack_watchers[current_user.id] = {
        "watcher": watcher,
        "running": True,
        "team": "connected",
    }
    return {"connected": True, "team": "connected"}


@router.post("/slack/disconnect")
async def disconnect_slack(current_user: User = Depends(get_current_user)):
    entry = user_slack_watchers.pop(current_user.id, None)
    if entry and entry.get("watcher"):
        try:
            await entry["watcher"].stop()
        except Exception:
            pass
    return {"connected": False}


@router.get("/slack/info")
def slack_info(current_user: User = Depends(get_current_user)):
    entry = user_slack_watchers.get(current_user.id)
    return {
        "connected": bool(entry and entry.get("running")),
        "team": entry.get("team") if entry else None,
    }


@router.post("/jina/connect")
async def connect_jina(
    body: JinaConnectRequest,
    current_user: User = Depends(get_current_user),
):
    global _JINA_WATCHER
    from backend.watchers.jina_watcher import JinaWatcher
    if not _JINA_WATCHER:
        _JINA_WATCHER = JinaWatcher()
        _JINA_WATCHER.set_callback(_jina_callback)
        await _JINA_WATCHER.start()
    _JINA_WATCHER.add_profile(body.platform, body.handle)

    # Track per-user profiles so list_sources is truthful per user.
    uid = current_user.id
    if uid not in user_jina_profiles:
        user_jina_profiles[uid] = {}
    if body.platform not in user_jina_profiles[uid]:
        user_jina_profiles[uid][body.platform] = []
    if body.handle not in user_jina_profiles[uid][body.platform]:
        user_jina_profiles[uid][body.platform].append(body.handle)

    return {"connected": True, "platform": body.platform, "handle": body.handle}


@router.post("/jina/disconnect")
async def disconnect_jina(
    body: JinaDisconnectRequest,
    current_user: User = Depends(get_current_user),
):
    if _JINA_WATCHER:
        _JINA_WATCHER.remove_profile(body.platform, body.handle)

    uid = current_user.id
    if uid in user_jina_profiles and body.platform in user_jina_profiles[uid]:
        user_jina_profiles[uid][body.platform] = [
            h for h in user_jina_profiles[uid][body.platform] if h != body.handle
        ]
    return {"connected": False, "platform": body.platform, "handle": body.handle}


@router.get("/jina/profiles")
def jina_profiles(current_user: User = Depends(get_current_user)):
    return {"profiles": user_jina_profiles.get(current_user.id, {})}


async def _verify_token(token: str) -> dict | None:
    try:
        from telegram import Bot
        bot = Bot(token=token)
        me = await bot.get_me()
        return {"id": me.id, "username": me.username, "first_name": me.first_name}
    except Exception:
        return None


async def _tg_reply_handler(update, msg: dict):
    import logging
    logger = logging.getLogger("vigil.sources")
    ext_id = str(msg.get("group_external_id", ""))
    if not ext_id:
        return
    db = SessionLocal()
    try:
        from backend.models import Group
        uid = msg.get("user_id", 1)
        group = db.query(Group).filter(
            Group.user_id == uid,
            Group.source == "telegram",
            Group.external_id == ext_id,
        ).first()
        if not group or not group.reply_enabled:
            return
        from backend.schemas import MessageIn
        from backend.classifier.classification_service import classify_message
        from backend.models import Message as MessageModel
        db_msg = MessageModel(
            group_id=group.id,
            source="telegram",
            sender=msg.get("sender", "?"),
            text=msg.get("text", ""),
            timestamp=msg.get("timestamp"),
        )
        db.add(db_msg)
        db.commit()
        db.refresh(db_msg)
        message_in = MessageIn(source="telegram", group_name=msg.get("group_name", ""), sender=msg.get("sender", ""), text=msg.get("text", ""))
        await classify_message(db, db_msg, message_in)
        db.refresh(db_msg)

        if db_msg.importance_score is not None and db_msg.importance_score >= settings.importance_threshold:
            import httpx
            prompt = (
                f"You are in a Telegram group called '{msg.get('group_name', '')}'. "
                f"User @{msg.get('sender', '')} said: \"{msg.get('text', '')}\". "
                "Reply helpfully and concisely (max 2 sentences). Sign with — Vigil"
            )
            provider_cfg = None
            if settings.gmi_api_key:
                provider_cfg = {"key": settings.gmi_api_key, "model": settings.gmi_model, "url": settings.gmi_base_url}
            elif settings.groq_api_key:
                provider_cfg = {"key": settings.groq_api_key, "model": settings.groq_model, "url": "https://api.groq.com/openai/v1"}
            elif settings.openrouter_api_key:
                provider_cfg = {"key": settings.openrouter_api_key, "model": settings.openrouter_model, "url": settings.openrouter_base_url}
            if provider_cfg:
                async with httpx.AsyncClient(timeout=30) as client:
                    resp = await client.post(
                        f"{provider_cfg['url'].rstrip('/')}/chat/completions",
                        headers={"Authorization": f"Bearer {provider_cfg['key']}", "Content-Type": "application/json"},
                        json={"model": provider_cfg["model"], "messages": [{"role": "user", "content": prompt}], "max_tokens": 200},
                    )
                    if resp.status_code == 200:
                        reply_text = resp.json()["choices"][0]["message"]["content"]
                        await update.message.reply_text(reply_text[:500])
    except Exception as e:
        logger.warning("auto-reply failed: %s", e)
    finally:
        db.close()


async def _tg_callback_async(msg: dict):
    await _save_and_broadcast(msg)


async def _generate_reply(text: str, sender: str, group_name: str, source: str) -> str | None:
    """Generate a concise auto-reply via Groq/OpenRouter, or None if no LLM configured."""
    if not (settings.groq_api_key or settings.openrouter_api_key):
        return None
    import httpx
    prompt = (
        f"You are Vigil, an AI assistant monitoring a {source} conversation in group "
        f"'{group_name}'. {sender} said: \"{text}\". "
        "Reply helpfully and concisely (max 2 sentences). Sign with — Vigil"
    )
    provider_cfg = None
    if settings.gmi_api_key:
        provider_cfg = {"key": settings.gmi_api_key, "model": settings.gmi_model, "url": settings.gmi_base_url}
    elif settings.groq_api_key:
        provider_cfg = {"key": settings.groq_api_key, "model": settings.groq_model, "url": "https://api.groq.com/openai/v1"}
    elif settings.openrouter_api_key:
        provider_cfg = {"key": settings.openrouter_api_key, "model": settings.openrouter_model, "url": settings.openrouter_base_url}
    if not provider_cfg:
        return None
    try:
        async with httpx.AsyncClient(timeout=30) as client:
            resp = await client.post(
                f"{provider_cfg['url'].rstrip('/')}/chat/completions",
                headers={"Authorization": f"Bearer {provider_cfg['key']}", "Content-Type": "application/json"},
                json={"model": provider_cfg["model"], "messages": [{"role": "user", "content": prompt}], "max_tokens": 200},
            )
            if resp.status_code == 200:
                return resp.json()["choices"][0]["message"]["content"].strip()[:500]
    except Exception:
        return None
    return None


async def _start_watcher(token: str):
    global _TG_WATCHER
    await _stop_watcher()
    from backend.watchers.telegram_watcher import TelegramWatcher
    watcher = TelegramWatcher(token)
    watcher.set_message_callback(_tg_callback_async)
    watcher.set_reply_handler(_tg_reply_handler)
    _TG_WATCHER = watcher
    await watcher.start()


async def _stop_watcher():
    global _TG_WATCHER
    if _TG_WATCHER:
        try:
            await _TG_WATCHER.stop()
        except Exception:
            pass
        _TG_WATCHER = None


async def init_telegram_bot():
    if settings.telegram_bot_token:
        result = await _verify_token(settings.telegram_bot_token)
        if result:
            global TELEGRAM_BOT_INFO
            TELEGRAM_BOT_INFO = result
            await _start_watcher(settings.telegram_bot_token)


class WhatsAppConnectRequest(BaseModel):
    access_token: str
    phone_number_id: str
    verify_token: str
    app_secret: str = ""


class WhatsAppSendRequest(BaseModel):
    to: str
    text: str


class BaileysConnectRequest(BaseModel):
    pairing_code: str = ""


@router.post("/whatsapp/connect")
async def whatsapp_connect(
    body: WhatsAppConnectRequest,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    duplicate = db.query(User).filter(
        User.whatsapp_phone_number_id == body.phone_number_id,
        User.id != current_user.id,
    ).first()
    if duplicate:
        raise HTTPException(status_code=409, detail="Phone number is already connected")

    current_user.whatsapp_access_token = body.access_token
    current_user.whatsapp_phone_number_id = body.phone_number_id
    current_user.whatsapp_verify_token = body.verify_token
    current_user.whatsapp_app_secret = body.app_secret or settings.whatsapp_app_secret or None
    db.commit()

    return {
        "connected": False,
        "configured": True,
        "status": "configured",
        "phone_number_id": body.phone_number_id,
    }


@router.post("/whatsapp/baileys/connect")
async def whatsapp_baileys_connect(
    body: BaileysConnectRequest,
    request: Request,
    current_user: User = Depends(get_current_user),
):
    """Start a WhatsApp device-link session via the Baileys Node sidecar.

    The sidecar stores the login like WhatsApp Web (QR / pairing code) and mimics
    human behavior to reduce ban risk. The Python backend proxies to it and
    registers a webhook so inbound WhatsApp messages flow into Vigil.
    """
    import httpx

    sid = str(current_user.id)
    payload = {"sid": sid}
    if body.pairing_code:
        payload["pairing_code"] = body.pairing_code

    try:
        async with httpx.AsyncClient(timeout=12) as client:
            resp = await client.post(f"{settings.wa_bridge_url}/connect", json=payload)
            data = resp.json()
            # Register this user's inbound-message webhook on the sidecar so new
            # WhatsApp messages are saved/broadcast to the live feed. The sidecar
            # (Node) POSTs inbound messages here.
            # Prefer an explicit WA_WEBHOOK_BASE; otherwise derive it from how
            # this request reached us (works for localhost, LAN IP or a tunnel)
            # so a stale hardcoded host can never break inbound ingestion.
            webhook_base = (
                settings.wa_webhook_base
                or str(request.base_url).rstrip("/")
                or "http://127.0.0.1:8002"
            )
            await client.post(
                f"{settings.wa_bridge_url}/webhook",
                json={
                    "sid": sid,
                    "url": f"{webhook_base}/api/whatsapp/baileys/inbound",
                },
            )
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Baileys connect failed: {e}")

    user_baileys_sessions[current_user.id] = {
        "state": data.get("state", "pending"),
        "linked": data.get("linked", False),
        "pairing_code": data.get("pairing_code"),
        "qr_data_url": data.get("qr_data_url"),
        "started_at": time.time(),
    }
    return {
        "connected": bool(data.get("linked")),
        "configured": True,
        "mode": "baileys",
        "status": data.get("state", "pending"),
        "qr_data_url": data.get("qr_data_url"),
        "pairing_code": data.get("pairing_code"),
    }


@router.post("/whatsapp/baileys/send")
async def whatsapp_baileys_send(
    body: WhatsAppSendRequest,
    current_user: User = Depends(get_current_user),
):
    """Send a WhatsApp message via the Baileys sidecar (human-like)."""
    import httpx

    try:
        async with httpx.AsyncClient(timeout=20) as client:
            resp = await client.post(
                f"{settings.wa_bridge_url}/send",
                json={"sid": str(current_user.id), "to": body.to, "text": body.text},
            )
            resp.raise_for_status()
            return resp.json()
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Baileys send failed: {e}")


@router.get("/whatsapp/baileys/status")
async def whatsapp_baileys_status(
    current_user: User = Depends(get_current_user),
):
    import httpx

    try:
        async with httpx.AsyncClient(timeout=8) as client:
            resp = await client.get(
                f"{settings.wa_bridge_url}/status", params={"sid": str(current_user.id)}
            )
            return resp.json()
    except Exception as e:
        return {"state": "unreachable", "detail": str(e)}


@router.get("/whatsapp/baileys/qr")
async def whatsapp_baileys_qr(
    current_user: User = Depends(get_current_user),
):
    """The pairing QR code and phone pairing code for WhatsApp Web.

    The Baileys sidecar owns the session, so the phone asks the backend and
    the backend asks the sidecar. The image comes back as a data URL the app
    can render without a second request.
    """
    import httpx

    try:
        async with httpx.AsyncClient(timeout=20) as client:
            resp = await client.get(
                f"{settings.wa_bridge_url}/qr", params={"sid": str(current_user.id)}
            )
            if resp.status_code != 200:
                return {
                    "state": "bridge_error",
                    "qr_data_url": "",
                    "pairing_code": "",
                    "detail": f"bridge returned HTTP {resp.status_code}",
                }
            data = resp.json()
            return {
                "state": data.get("state") or "waiting_for_scan",
                "qr_data_url": data.get("qr_data_url") or "",
                "pairing_code": data.get("pairing_code") or "",
            }
    except Exception as e:
        return {
            "state": "unreachable",
            "qr_data_url": "",
            "pairing_code": "",
            "detail": str(e),
        }


@router.get("/whatsapp/baileys/messages")
async def whatsapp_baileys_messages(
    chat: str | None = None,
    limit: int = 25,
    current_user: User = Depends(get_current_user),
):
    """Read recent WhatsApp messages for the current user (optionally filtered
    by chat JID). Proxies the Baileys sidecar store."""
    import httpx

    try:
        async with httpx.AsyncClient(timeout=10) as client:
            resp = await client.post(
                f"{settings.wa_bridge_url}/messages",
                json={"sid": str(current_user.id), "chat": chat, "limit": limit},
            )
            return resp.json()
    except Exception as e:
        return {"messages": [], "error": str(e)}


@router.get("/whatsapp/baileys/chats")
async def whatsapp_baileys_chats(
    current_user: User = Depends(get_current_user),
):
    """List recent WhatsApp chats (groups + DMs) for the current user."""
    import httpx

    try:
        async with httpx.AsyncClient(timeout=10) as client:
            resp = await client.post(
                f"{settings.wa_bridge_url}/chats",
                json={"sid": str(current_user.id)},
            )
            return resp.json()
    except Exception as e:
        return {"chats": [], "error": str(e)}


@router.post("/whatsapp/baileys/inbound")
async def whatsapp_baileys_inbound(request: Request):
    """Receives inbound WhatsApp messages forwarded by the Baileys sidecar.

    The sidecar POSTs here for the user whose session produced the message. The
    message is saved and broadcast to the live feed (WebSocket/SSE) so the
    app's NotificationSpeakService can read it aloud.
    """
    import json as _json

    try:
        body = _json.loads((await request.body()) or "{}")
    except Exception:
        body = {}

    text = body.get("text") or ""
    sender = body.get("sender_name") or "unknown"
    group = body.get("group_name") or "whatsapp"
    chat = body.get("chat") or ""

    # The sidecar posts the backend user id it was registered for as `sid`.
    # Resolve that to a real user (single-tenant MVP falls back to the first
    # user) instead of attributing every session's traffic to user 1.
    uid = 1
    raw_sid = str(body.get("sid") or "").strip()
    if raw_sid:
        try:
            uid = int(raw_sid)
        except ValueError:
            uid = 1
    try:
        sdb = SessionLocal()
        try:
            if not sdb.query(User).filter(User.id == uid).first():
                first = sdb.query(User).order_by(User.id).first()
                uid = first.id if first else 1
        finally:
            sdb.close()
    except Exception:
        uid = 1

    if text:
        await _save_and_broadcast(
            {
                "source": "whatsapp",
                "group_name": group,
                "group_external_id": chat or group,
                "sender": sender,
                "text": text[:2000],
                "timestamp": body.get("timestamp") or datetime.now(),
            },
            user_id=uid,
        )
    return {"ok": True}


@router.post("/whatsapp/disconnect")
async def whatsapp_disconnect(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    current_user.whatsapp_access_token = None
    current_user.whatsapp_phone_number_id = None
    current_user.whatsapp_verify_token = None
    current_user.whatsapp_app_secret = None
    db.commit()
    _WHATSAPP_LAST_SEEN_BY_USER.pop(current_user.id, None)
    return {"connected": False, "configured": False, "status": "disconnected"}


@router.post("/whatsapp/webhook")
async def whatsapp_webhook(request: Request, db: Session = Depends(get_db)):
    from backend.watchers.whatsapp_watcher import check_signature, process_webhook
    body_bytes = await request.body()
    import json
    try:
        body = json.loads(body_bytes)
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail="Invalid JSON")

    phone_ids = {
        change.get("value", {}).get("metadata", {}).get("phone_number_id")
        for entry in body.get("entry", [])
        for change in entry.get("changes", [])
    }
    phone_ids.discard(None)
    if len(phone_ids) != 1:
        raise HTTPException(status_code=400, detail="Missing or ambiguous phone_number_id")
    phone_number_id = phone_ids.pop()
    owner = db.query(User).filter(
        User.whatsapp_phone_number_id == str(phone_number_id)
    ).first()
    if not owner:
        raise HTTPException(status_code=404, detail="Unknown phone_number_id")

    sig = request.headers.get("x-hub-signature-256")
    if not check_signature(body_bytes, sig, owner.whatsapp_app_secret):
        raise HTTPException(status_code=401, detail="Invalid signature")

    async def callback(msg: dict):
        msg["user_id"] = owner.id
        await _save_and_broadcast(msg, owner.id)

    await process_webhook(body, callback=callback)
    _WHATSAPP_LAST_SEEN_BY_USER[owner.id] = time.time()
    return {"status": "ok"}


@router.get("/whatsapp/webhook")
async def whatsapp_webhook_verify(
    hub_mode: str = Query("", alias="hub.mode"),
    hub_verify_token: str = Query("", alias="hub.verify_token"),
    hub_challenge: str = Query("", alias="hub.challenge"),
    db: Session = Depends(get_db),
):
    from backend.watchers.whatsapp_watcher import verify_webhook
    owner = db.query(User).filter(
        User.whatsapp_verify_token == hub_verify_token
    ).first()
    if not owner:
        return Response(status_code=403, content="Verification failed")
    result = verify_webhook(
        hub_mode,
        hub_verify_token,
        hub_challenge,
        owner.whatsapp_verify_token,
    )
    if result is not None:
        return Response(content=str(result), media_type="text/plain")
    return Response(status_code=403, content="Verification failed")


@router.get("/whatsapp/status")
async def whatsapp_status(current_user: User = Depends(get_current_user)):
    configured = bool(
        current_user.whatsapp_access_token and current_user.whatsapp_phone_number_id
    )
    last_seen = _WHATSAPP_LAST_SEEN_BY_USER.get(current_user.id)
    active = bool(last_seen and time.time() - last_seen < 600)
    return {
        "connected": active,
        "configured": configured,
        "status": "active" if active else "configured" if configured else "disconnected",
        "last_seen": last_seen,
    }


@router.post("/whatsapp/send")
async def whatsapp_send(
    body: WhatsAppSendRequest,
    current_user: User = Depends(get_current_user),
):
    from backend.watchers.whatsapp_watcher import send_message
    result = await send_message(
        body.to,
        body.text,
        access_token=current_user.whatsapp_access_token,
        phone_number_id=current_user.whatsapp_phone_number_id,
    )
    return result


@router.post("/whatsapp/message")
async def whatsapp_message_legacy(
    body: dict,
    current_user: User = Depends(get_current_user),
):
    global _WHATSAPP_WEB_LAST_SEEN
    _WHATSAPP_WEB_LAST_SEEN = time.time()
    from backend.models import Group, Message
    from backend.classifier.classification_service import classify_message
    from backend.schemas import MessageIn

    group_name = body.get("group_name", "WhatsApp")
    sender = body.get("sender", "Unknown")
    text = body.get("text", "")
    if not text:
        return {"ok": False, "error": "empty text"}

    db = SessionLocal()
    try:
        group = db.query(Group).filter(
            Group.user_id == current_user.id,
            Group.source == "whatsapp",
            Group.name == group_name,
        ).first()
        if not group:
            group = Group(
                source="whatsapp",
                name=group_name,
                external_id=group_name,
                user_id=current_user.id,
            )
            db.add(group)
            db.commit()
            db.refresh(group)

        msg_body = MessageIn(source="whatsapp", group_name=group_name, sender=sender, text=text)
        db_msg = Message(group_id=group.id, source="whatsapp", sender=sender, text=text, timestamp=datetime.now())
        db.add(db_msg)
        db.commit()
        db.refresh(db_msg)

        await classify_message(db, db_msg, msg_body)
        db.refresh(db_msg)

        import asyncio
        try:
            from backend.websocket_manager import ws_manager
            asyncio.create_task(ws_manager.broadcast({
                "type": "alert",
                "source": "whatsapp",
                "sender": sender,
                "group_name": group_name,
                "text": text[:500],
            }, group.user_id))
        except Exception:
            pass

        reply = None
        try:
            if db_msg.importance_score is not None and db_msg.importance_score >= settings.importance_threshold:
                reply = await _generate_reply(text, sender, group_name, "WhatsApp")
        except Exception:
            reply = None

        return {"ok": True, "message_id": db_msg.id, "score": db_msg.importance_score, "reply": reply}
    finally:
        db.close()
