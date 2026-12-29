"""The shared model pool.

Every account, free or signed in, draws from one allowance. The model
provider is the limit, not the user, so the pool is shared across everybody:
one budget for the whole system, a fair share per person so one loud caller
cannot eat it, and the admin gets the leftover capacity when nobody else is
waiting.

The window counter lives in Redis when it is available, so several API
instances share one budget. The per person fairness is kept in process, where
it belongs: it is about one device, not about the whole fleet.
"""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field

from backend.config import settings

log = logging.getLogger("vigil.llmpool")


@dataclass
class PoolState:
    limit: int
    window: int
    used: int = 0
    in_flight: int = 0
    waiting: int = 0
    per_user: dict[str, int] = field(default_factory=dict)
    window_started: float = field(default_factory=time.time)


class LLMPool:
    """One shared allowance for the model, with a fair share per person."""

    def __init__(self) -> None:
        self._lock = asyncio.Lock()
        self._inflight: dict[str, int] = {}
        self._waiting: dict[str, int] = {}
        self._redis = None
        self._redis_checked = False

    def _redis_client(self):
        if self._redis_checked:
            return self._redis
        self._redis_checked = True
        if not settings.redis_url:
            return None
        try:
            import redis

            client = redis.from_url(
                settings.redis_url,
                socket_connect_timeout=1,
                socket_timeout=1,
                decode_responses=True,
            )
            client.ping()
            self._redis = client
        except Exception:
            self._redis = None
            log.warning("redis unavailable for the model pool; using one process")
        return self._redis

    def _window_key(self, role: str) -> str:
        bucket = int(time.time() // settings.llm_shared_window)
        return f"vigil:llmpool:{role}:{bucket}"

    def _used_in_window(self, role: str) -> int:
        redis = self._redis_client()
        if redis is None:
            return self._used_local.get(role, 0)
        try:
            key = self._window_key(role)
            value = redis.get(key)
            if value is None:
                return 0
            return int(value)
        except Exception:
            return self._used_local.get(role, 0)

    @property
    def _used_local(self) -> dict[str, int]:
        if not hasattr(self, "_used_local_store"):
            self._used_local_store: dict[str, int] = {}
        return self._used_local_store

    def _take_window_slot(self, role: str) -> bool:
        limit = self._limit_for(role)
        redis = self._redis_client()
        if redis is None:
            used = self._used_local.get(role, 0)
            if used >= limit:
                return False
            self._used_local[role] = used + 1
            return True
        try:
            key = self._window_key(role)
            pipe = redis.pipeline()
            pipe.incr(key)
            pipe.expire(key, settings.llm_shared_window + 2)
            count = pipe.execute()[0]
            if count > limit:
                redis.decr(key)
                return False
            return True
        except Exception:
            used = self._used_local.get(role, 0)
            if used >= limit:
                return False
            self._used_local[role] = used + 1
            return True

    def _release_window_slot(self, role: str) -> None:
        redis = self._redis_client()
        if redis is None:
            used = self._used_local.get(role, 0)
            self._used_local[role] = max(0, used - 1)
            return
        try:
            redis.decr(self._window_key(role))
        except Exception:
            pass

    def _limit_for(self, role: str) -> int:
        if role == "admin":
            return settings.llm_shared_limit_admin
        return settings.llm_shared_limit

    async def acquire(
        self,
        user_key: str,
        role: str = "user",
        timeout: float | None = None,
    ) -> bool:
        """Take a slot from the shared pool.

        The wait ends when the person has a fair share of the pool free, when
        the window has room, or when the timeout runs out.
        """
        limit = self._limit_for(role)
        wait = settings.llm_queue_timeout if timeout is None else timeout
        deadline = time.time() + wait
        while True:
            async with self._lock:
                mine = self._inflight.get(user_key, 0)
                if mine < settings.llm_shared_per_user:
                    if self._take_window_slot(role):
                        self._inflight[user_key] = mine + 1
                        return True
                waiting = self._waiting.get(user_key, 0)
                self._waiting[user_key] = waiting + 1
            if time.time() >= deadline:
                async with self._lock:
                    waiting = self._waiting.get(user_key, 0)
                    self._waiting[user_key] = max(0, waiting - 1)
                return False
            await asyncio.sleep(settings.llm_queue_poll)

    async def release(self, user_key: str, role: str = "user") -> None:
        async with self._lock:
            current = self._inflight.get(user_key, 0)
            if current <= 1:
                self._inflight.pop(user_key, None)
            else:
                self._inflight[user_key] = current - 1
        self._release_window_slot(role)

    def state(self) -> dict:
        total_waiting = sum(self._waiting.values())
        return {
            "limit": settings.llm_shared_limit,
            "admin_limit": settings.llm_shared_limit_admin,
            "window": settings.llm_shared_window,
            "per_user": settings.llm_shared_per_user,
            "used": self._used_in_window("user"),
            "in_flight": sum(self._inflight.values()),
            "waiting": total_waiting,
            "people": dict(self._inflight),
            "queue_timeout": settings.llm_queue_timeout,
        }


llm_pool = LLMPool()


class PoolBusy(Exception):
    """The shared allowance is full right now."""


async def run_in_pool(coro_factory, user_key: str, role: str = "user"):
    """Run one model call inside the shared pool.

    The caller gets the answer, or PoolBusy when the shared allowance is full
    and the wait would be too long.
    """
    got = await llm_pool.acquire(user_key, role)
    if not got:
        raise PoolBusy("The shared model allowance is busy. Try again in a moment.")
    try:
        return await coro_factory()
    finally:
        await llm_pool.release(user_key, role)
