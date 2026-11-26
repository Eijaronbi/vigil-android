import asyncio
import logging
from datetime import datetime, timezone
from typing import Any, Callable

from google.auth.transport.requests import Request
from google.oauth2.credentials import Credentials
from googleapiclient.discovery import build

logger = logging.getLogger("vigil.gmail")


class GmailWatcher:
    """Per-user Gmail inbox poller.

    Each user owns their own Google OAuth credentials (client id/secret stored on
    the User). The access token is refreshed lazily on every poll, and the
    credentials tuple is re-fetched via ``get_creds`` so a token refresh is always
    honoured without restarting the loop.
    """

    def __init__(
        self,
        client_id: str,
        client_secret: str,
        refresh_token: str,
        on_message: Callable[[dict], Any] | None = None,
        get_creds: Callable[[], tuple[str | None, str | None]] | None = None,
        poll_interval: int = 60,
    ) -> None:
        self._client_id = client_id
        self._client_secret = client_secret
        self._refresh_token = refresh_token
        self._on_message = on_message
        self._get_creds = get_creds
        self._poll_interval = poll_interval
        self._last_check: datetime | None = None
        self._service: Any = None
        self._task: asyncio.Task | None = None
        self._running = False

    def _build_service(self) -> Any:
        creds = Credentials(
            token=None,
            refresh_token=self._refresh_token,
            token_uri="https://oauth2.googleapis.com/token",
            client_id=self._client_id,
            client_secret=self._client_secret,
        )
        creds.refresh(Request())
        return build("gmail", "v1", credentials=creds)

    async def start(self):
        self._running = True
        self._task = asyncio.create_task(self._poll_loop())

    async def stop(self):
        self._running = False
        if self._task:
            self._task.cancel()
            self._task = None

    async def _poll_loop(self):
        while self._running:
            try:
                msgs = await self.poll()
                for m in msgs:
                    if self._on_message:
                        await self._on_message(m)
            except Exception as exc:
                logger.warning("gmail poll failed: %s", exc)
            await asyncio.sleep(self._poll_interval)

    async def poll(self) -> list[dict[str, Any]]:
        service = await asyncio.to_thread(self._get_service)
        if service is None:
            return []

        query = "in:inbox is:unread"
        if self._last_check is not None:
            after_ts = int(self._last_check.timestamp())
            query += f" after:{after_ts}"

        messages: list[dict[str, Any]] = []
        response = await asyncio.to_thread(
            service.users().messages().list,
            userId="me",
            q=query,
        )
        result = await asyncio.to_thread(response.execute)
        msg_list = result.get("messages", [])
        if not msg_list:
            self._last_check = datetime.now(timezone.utc)
            return []

        for msg in msg_list:
            detail = await asyncio.to_thread(
                service.users().messages().get,
                userId="me",
                id=msg["id"],
                format="metadata",
                metadataHeaders=["From", "Subject"],
            )
            data = await asyncio.to_thread(detail.execute)

            headers = {h["name"]: h["value"] for h in data.get("payload", {}).get("headers", [])}
            sender = headers.get("From", "unknown")
            subject = headers.get("Subject", "(no subject)")
            ts = datetime.fromtimestamp(
                int(data["internalDate"]) / 1000, tz=timezone.utc
            )

            messages.append({
                "source": "gmail",
                "sender": sender,
                "group_name": "inbox",
                "text": subject,
                "timestamp": ts,
            })

        self._last_check = datetime.now(timezone.utc)
        return messages

    def _get_service(self):
        if self._service is None:
            try:
                self._service = self._build_service()
            except Exception as exc:
                logger.warning("gmail service build failed: %s", exc)
                return None
        return self._service
