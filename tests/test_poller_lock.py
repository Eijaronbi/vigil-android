"""Tests for the cross-process Telegram poller lock."""

from __future__ import annotations

import sys
import types

import pytest

from backend.watchers import poller_lock


class FakeRedis:
    def __init__(self) -> None:
        self.store: dict[str, str] = {}
        self.ttl: dict[str, int] = {}

    def set(self, key, value, nx=False, ex=None):
        if nx and key in self.store:
            return False
        self.store[key] = value
        if ex:
            self.ttl[key] = ex
        return True

    def get(self, key):
        return self.store.get(key)

    def eval(self, script, numkeys, key, owner, ttl=None):
        if self.store.get(key) != owner:
            return 0
        if "expire" in script:
            self.ttl[key] = int(ttl)
        else:
            self.store.pop(key, None)
        return 1


@pytest.fixture
def fake_redis(monkeypatch):
    redis = FakeRedis()
    monkeypatch.setattr(poller_lock, "_redis", lambda: redis)
    return redis


def test_lock_key_is_token_scoped_and_stable():
    key_a = poller_lock.token_lock_key("token-a")
    key_b = poller_lock.token_lock_key("token-b")
    assert key_a != key_b
    assert key_a == poller_lock.token_lock_key("token-a")
    assert "token-a" not in key_a
    assert key_a.startswith("vigil:telegram:poller:")


def test_only_one_owner_acquires_the_lock(fake_redis):
    first, holder = poller_lock.acquire("token-a")
    assert first is True
    assert holder == poller_lock.owner_id()

    second, holder = poller_lock.acquire("token-a")
    assert second is False
    assert holder


def test_different_tokens_do_not_block_each_other(fake_redis):
    assert poller_lock.acquire("token-a")[0] is True
    assert poller_lock.acquire("token-b")[0] is True


def test_refresh_extends_only_for_the_owner(fake_redis):
    poller_lock.acquire("token-a")
    owner = poller_lock.owner_id()
    assert poller_lock.refresh("token-a", owner) is True
    assert fake_redis.ttl[poller_lock.token_lock_key("token-a")] == (
        poller_lock.LOCK_TTL_SECONDS
    )
    assert poller_lock.refresh("token-a", "someone-else") is False


def test_release_frees_the_lock_for_the_next_worker(fake_redis):
    poller_lock.acquire("token-a")
    owner = poller_lock.owner_id()
    assert poller_lock.release("token-a", owner) is True
    assert poller_lock.acquire("token-a")[0] is True


def test_lock_is_a_noop_without_redis(monkeypatch):
    monkeypatch.setattr(poller_lock, "_redis", lambda: None)
    acquired, holder = poller_lock.acquire("token-a")
    assert acquired is True
    assert holder is None
