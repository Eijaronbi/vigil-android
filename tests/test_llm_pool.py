"""The shared model pool: one allowance for everybody, fair per person."""

from __future__ import annotations

import asyncio

import pytest

from backend.config import settings as app_settings
from backend.llm_pool import LLMPool, llm_pool


@pytest.fixture()
def pool(monkeypatch):
    monkeypatch.setattr(app_settings, "redis_url", "")
    fresh = LLMPool()
    yield fresh


def test_one_person_may_hold_a_fair_share(pool):
    limit = app_settings.llm_shared_per_user
    taken = []
    for _ in range(limit):
        assert asyncio.get_event_loop_policy().new_event_loop().run_until_complete(
            pool.acquire("user:1")
        )
        taken.append(True)


def test_a_loud_caller_cannot_take_the_whole_allowance(pool):
    loop = asyncio.new_event_loop()
    try:
        for _ in range(app_settings.llm_shared_per_user):
            assert loop.run_until_complete(pool.acquire("user:1"))
        started = loop.time()
        got = loop.run_until_complete(
            pool.acquire("user:1", timeout=0.5)
        )
        assert got is False
        assert loop.time() - started >= 0.4
    finally:
        loop.close()


def test_another_person_is_not_locked_out_by_a_loud_one(pool):
    loop = asyncio.new_event_loop()
    try:
        for _ in range(app_settings.llm_shared_per_user):
            assert loop.run_until_complete(pool.acquire("user:1"))
        assert loop.run_until_complete(pool.acquire("user:2"))
    finally:
        loop.close()


def test_the_pool_reports_what_it_is_doing(pool):
    loop = asyncio.new_event_loop()
    try:
        assert loop.run_until_complete(pool.acquire("user:1"))
        state = pool.state()
        assert state["in_flight"] == 1
        assert state["limit"] == app_settings.llm_shared_limit
        assert state["per_user"] == app_settings.llm_shared_per_user
        assert "user:1" in state["people"]
    finally:
        loop.close()


def test_releasing_frees_the_share(pool):
    loop = asyncio.new_event_loop()
    try:
        assert loop.run_until_complete(pool.acquire("user:1"))
        loop.run_until_complete(pool.release("user:1"))
        assert pool.state()["in_flight"] == 0
        assert loop.run_until_complete(pool.acquire("user:1"))
    finally:
        loop.close()


def test_the_admin_gets_the_larger_share(pool):
    loop = asyncio.new_event_loop()
    try:
        assert loop.run_until_complete(pool.acquire("admin:1", "admin"))
        state = pool.state()
        assert state["admin_limit"] > state["limit"]
    finally:
        loop.close()


def test_every_account_draws_from_the_same_pool():
    """A free account and a signed in account share one allowance."""
    assert app_settings.llm_shared_limit > 0
    state = llm_pool.state()
    assert state["limit"] == app_settings.llm_shared_limit
    assert state["window"] == app_settings.llm_shared_window
