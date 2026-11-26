import hashlib
import hmac
import logging
from datetime import datetime, timezone

import httpx

logger = logging.getLogger("vigil.whatsapp")

WHATSAPP_API_BASE = "https://graph.facebook.com/v21.0"

_ACCESS_TOKEN = ""
_PHONE_NUMBER_ID = ""
_VERIFY_TOKEN = ""
_CALLBACK = None
_WEBHOOK_SECRET = ""


def configure(access_token: str, phone_number_id: str, verify_token: str, app_secret: str = ""):
    global _ACCESS_TOKEN, _PHONE_NUMBER_ID, _VERIFY_TOKEN, _WEBHOOK_SECRET
    _ACCESS_TOKEN = access_token
    _PHONE_NUMBER_ID = phone_number_id
    _VERIFY_TOKEN = verify_token
    _WEBHOOK_SECRET = app_secret or _WEBHOOK_SECRET


def is_configured() -> bool:
    return bool(_ACCESS_TOKEN and _PHONE_NUMBER_ID)


def set_callback(callback):
    global _CALLBACK
    _CALLBACK = callback


def verify_webhook(
    mode: str,
    token: str,
    challenge: str,
    verify_token: str | None = None,
):
    expected_token = verify_token if verify_token is not None else _VERIFY_TOKEN
    if mode == "subscribe" and expected_token and token == expected_token and challenge:
        return int(challenge)
    return None


def _headers(access_token: str) -> dict:
    return {
        "Authorization": f"Bearer {access_token}",
        "Content-Type": "application/json",
    }


async def send_message(
    to: str,
    text: str,
    *,
    access_token: str | None = None,
    phone_number_id: str | None = None,
) -> dict:
    token = access_token if access_token is not None else _ACCESS_TOKEN
    number_id = phone_number_id if phone_number_id is not None else _PHONE_NUMBER_ID
    if not token or not number_id:
        return {"ok": False, "error": "WhatsApp not configured"}
    payload = {
        "messaging_product": "whatsapp",
        "recipient_type": "individual",
        "to": to,
        "type": "text",
        "text": {"preview_url": False, "body": text},
    }
    try:
        async with httpx.AsyncClient(timeout=15) as client:
            resp = await client.post(
                f"{WHATSAPP_API_BASE}/{number_id}/messages",
                headers=_headers(token),
                json=payload,
            )
            data = resp.json()
            if resp.status_code == 200:
                return {"ok": True, "message_id": data.get("messages", [{}])[0].get("id")}
            return {"ok": False, "error": data}
    except Exception as e:
        return {"ok": False, "error": str(e)}


async def process_webhook(body: dict, callback=None):
    changes = []
    for entry in body.get("entry", []):
        for change in entry.get("changes", []):
            value = change.get("value", {})
            for msg in value.get("messages", []):
                chat = _extract_chat(msg, value)
                if chat:
                    changes.append(chat)
                    handler = callback if callback is not None else _CALLBACK
                    if handler:
                        await handler(chat)
    return changes


def _extract_chat(msg: dict, value: dict) -> dict | None:
    msg_type = msg.get("type")
    text = ""
    if msg_type == "text":
        text = msg.get("text", {}).get("body", "")
    elif msg_type in ("image", "video", "audio", "document"):
        text = f"[{msg_type}] {msg.get(msg_type, {}).get('caption', '') or ''}"
    elif msg_type == "interactive":
        interactive = msg.get("interactive", {})
        if interactive.get("type") == "button_reply":
            text = interactive.get("button_reply", {}).get("title", "")
        elif interactive.get("type") == "list_reply":
            text = interactive.get("list_reply", {}).get("title", "")

    if not text:
        return None

    profile = value.get("contacts", [{}])[0] if value.get("contacts") else {}
    sender_name = profile.get("profile", {}).get("name", "Unknown")
    wa_id = msg.get("from", "")
    chat_name = value.get("metadata", {}).get("display_phone_number", "WhatsApp")

    return {
        "source": "whatsapp",
        "sender": sender_name,
        "sender_id": wa_id,
        "group_name": chat_name,
        "text": text,
        "timestamp": datetime.now(timezone.utc).replace(tzinfo=None),
        "group_external_id": wa_id,
        "message_id": msg.get("id", ""),
    }


def check_signature(
    body: bytes,
    signature_header: str | None,
    app_secret: str | None = None,
) -> bool:
    secret = app_secret if app_secret is not None else _WEBHOOK_SECRET
    if not secret or not signature_header:
        return False
    expected = "sha256=" + hmac.new(
        secret.encode(), body, hashlib.sha256
    ).hexdigest()
    return hmac.compare_digest(expected, signature_header)
