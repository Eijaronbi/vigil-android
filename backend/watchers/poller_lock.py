"""Cross-process lock that keeps a single Telegram poller per bot token.

Telegram allows exactly one ``getUpdates`` long-poller per bot token. A second
poller on the same token is terminated with ``409 Conflict``, which silently
stops message delivery. A multi-worker deployment (uvicorn --workers N) starts
the startup hook once per worker, so every worker would otherwise try to poll
the same token.

The lock lives in Redis so all workers of one deployment share it:

* ``SET key owner NX EX ttl`` elects the owner;
* the owner refreshes the TTL while it keeps polling;
* a crashed owner loses the lock when the TTL expires and another worker takes
  over;
* when Redis is unavailable the lock is a no-op, so single-process deployments
  keep working (and the operator sees the Redis warning in the logs).
"""

from __future__ import annotations

import hashlib
import logging
import os
import socket
import time

log = logging.getLogger("vigil.poller_lock")

LOCK_TTL_SECONDS = 300
REFRESH_INTERVAL_SECONDS = 60


def token_lock_key(token: str) -> str:
    """Stable, non-reversible lock key for a bot token."""
    digest = hashlib.sha256(token.encode("utf-8")).hexdigest()[:32]
    return f"vigil:telegram:poller:{digest}"


def _redis():
    from backend.middleware import _redis

    return _redis()


def owner_id() -> str:
    return f"{socket.gethostname()}:{os.getpid()}"


def acquire(token: str) -> tuple[bool, str | None]:
    """Try to become the poller for ``token``.

    Returns ``(acquired, owner)``. ``owner`` is the current holder when the
    lock could not be acquired.
    """
    if not token:
        return False, None
    client = _redis()
    if client is None:
        return True, None
    key = token_lock_key(token)
    owner = owner_id()
    try:
        acquired = client.set(key, owner, nx=True, ex=LOCK_TTL_SECONDS)
    except Exception as exc:
        log.warning("poller lock unavailable for %s: %s", key, exc)
        return True, None
    if not acquired:
        try:
            holder = client.get(key)
        except Exception:
            holder = None
        return False, holder
    return True, owner


def refresh(token: str, owner: str) -> bool:
    """Extend the lock TTL while ``owner`` still holds it."""
    if not token or not owner:
        return False
    client = _redis()
    if client is None:
        return False
    key = token_lock_key(token)
    try:
        extended = client.eval(
            "if redis.call('get', KEYS[1]) == ARGV[1] then "
            "return redis.call('expire', KEYS[1], ARGV[2]) else return 0 end",
            1,
            key,
            owner,
            LOCK_TTL_SECONDS,
        )
    except Exception as exc:
        log.warning("poller lock refresh failed for %s: %s", key, exc)
        return False
    return bool(extended)


def release(token: str, owner: str) -> bool:
    """Release the lock on shutdown so another worker can take over quickly."""
    if not token or not owner:
        return False
    client = _redis()
    if client is None:
        return False
    key = token_lock_key(token)
    try:
        return bool(
            client.eval(
                "if redis.call('get', KEYS[1]) == ARGV[1] then "
                "return redis.call('del', KEYS[1]) else return 0 end",
                1,
                key,
                owner,
            )
        )
    except Exception:
        return False


def heartbeat_loop(token: str, owner: str, stop: "object") -> None:
    """Refresh the lock periodically until ``stop`` is set."""
    import asyncio

    async def _run() -> None:
        while not stop.is_set():
            await asyncio.sleep(REFRESH_INTERVAL_SECONDS)
            if not refresh(token, owner):
                log.warning(
                    "lost Telegram poller lock for token %s",
                    token_lock_key(token),
                )
                return

    try:
        asyncio.get_running_loop().create_task(_run())
    except RuntimeError:
        pass


class StopFlag:
    """Minimal stop flag usable from sync and async code."""

    def __init__(self) -> None:
        self._event = None

    def is_set(self) -> bool:
        if self._event is not None:
            return self._event.is_set()
        return False

    def set(self) -> None:
        if self._event is not None:
            self._event.set()

    def bind(self, event) -> None:
        self._event = event


def wait_for_owner(timeout: float = 0.0) -> str:
    """Best-effort helper used by tests and diagnostics."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        return owner_id()
    return owner_id()
