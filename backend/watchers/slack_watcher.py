"""Slack workspace watcher for VIGIL (polling, per-user bot token).

Uses Slack's Web API: list public/private channels the bot is in, then poll
conversations.history for new messages and emit them via a callback. Requires a
bot token (xoxb-...) with the appropriate scopes (channels:read,
channels:history, groups:read, groups:history). A true Events-API websocket is
more real-time but needs a separate RTM/Events connection; polling keeps it
dependency-light and consistent with the other watchers.
"""

import asyncio
import time

import httpx

SLACK_API = "https://slack.com/api"


class SlackWatcher:
    def __init__(self, token: str, on_message=None, poll_interval: int = 60):
        self.token = token
        self.on_message = on_message
        self.poll_interval = poll_interval
        self._seen: set[str] = set()
        self._task: asyncio.Task | None = None
        self._running = False
        self._team = None

    async def start(self):
        identity = await self._api("auth.test", {})
        if not identity.get("team_id") or not identity.get("user_id"):
            raise ValueError("Slack authentication failed")
        self._team = identity.get("team") or identity["team_id"]
        self._running = True
        self._task = asyncio.create_task(self._loop())

    async def stop(self):
        self._running = False
        if self._task:
            self._task.cancel()
            self._task = None

    async def _loop(self):
        while self._running:
            try:
                await self._poll_all()
            except Exception:
                pass
            await asyncio.sleep(self.poll_interval)

    async def _headers(self):
        return {"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"}

    async def _api(self, path: str, params: dict):
        async with httpx.AsyncClient(timeout=20) as client:
            resp = await client.post(f"{SLACK_API}/{path}", headers=await self._headers(), json=params)
            if resp.status_code != 200:
                return {}
            data = resp.json()
            if not data.get("ok"):
                return {}
            return data

    async def _poll_all(self):
        # Discover the team name once (for group_name labels).
        if self._team is None:
            auth = await self._api("auth.test", {})
            self._team = (auth.get("team") or "slack") if auth else "slack"

        channels = await self._api("conversations.list", {"types": "public_channel,private_channel", "limit": 200})
        for ch in channels.get("channels", []):
            cid = ch.get("id")
            name = ch.get("name") or cid
            if not cid:
                continue
            hist = await self._api("conversations.history", {"channel": cid, "limit": 20})
            for msg in hist.get("messages", []):
                text = msg.get("text") or ""
                ts = msg.get("ts") or ""
                user = msg.get("user") or msg.get("username") or "unknown"
                key = f"{cid}:{ts}"
                if not text or key in self._seen:
                    continue
                self._seen.add(key)
                item = {
                    "source": "slack",
                    "sender": user,
                    "group_name": f"Slack/{self._team}/{name}",
                    "text": text[:2000],
                    "timestamp": float(ts) if ts else time.time(),
                }
                if self.on_message:
                    try:
                        await self.on_message(item)
                    except Exception:
                        pass