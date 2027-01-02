from __future__ import annotations

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.database import get_db
from backend.main import app
from backend.models import Base, User
from backend.routers.voice import AgentTurnRequest, _llm_agent_turn, _run_tools
from backend.voice_tools import ask_agent, run_tool, run_workflow, web_search

engine = create_engine(
    "sqlite:///:memory:",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)
TestSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def override_get_db():
    db = TestSessionLocal()
    try:
        yield db
    finally:
        db.close()


client = TestClient(app)


@pytest.fixture(autouse=True)
def setup_db():
    Base.metadata.create_all(bind=engine)
    app.dependency_overrides[get_db] = override_get_db
    yield
    app.dependency_overrides.pop(get_db, None)
    Base.metadata.drop_all(bind=engine)


@pytest.fixture()
def db():
    session = TestSessionLocal()
    try:
        yield session
    finally:
        session.close()


@pytest.fixture()
def user(db):
    account = User(name="Tool User", email="tools@vigil.test")
    db.add(account)
    db.commit()
    db.refresh(account)
    return account


async def test_web_search_uses_the_search_service(monkeypatch):
    async def _search(query: str) -> str:
        return f"results for {query}"

    monkeypatch.setattr("backend.voice_tools.search_web", _search)

    assert await web_search("weather") == "results for weather"


async def test_web_fetch_reads_the_page(monkeypatch):
    async def _fetch(url: str) -> str:
        return f"page at {url}"

    monkeypatch.setattr("backend.voice_tools.fetch_url", _fetch)

    assert "example.com" in await run_tool(None, None, "web_fetch", {"url": "https://example.com"})


async def test_unknown_tool_is_reported():
    assert "do not know" in await run_tool(None, None, "teleport", {})


async def test_ask_agent_says_when_nothing_is_connected(db, user):
    answer = await ask_agent(db, user, "claude", "write a haiku")

    assert "not connected" in answer.lower()


async def test_ask_agent_runs_the_connected_server(db, user, monkeypatch):
    def _connected(_db, _user_id):
        return {"claude"}

    async def _execute(_db, _user_id, connector_id, operation, params=None):
        assert connector_id == "claude"
        if operation == "agent.sessions":
            return [{"id": "session-1"}]
        if operation == "agent.prompt":
            return {"reply": "a haiku about rain"}
        return {}

    monkeypatch.setattr(
        "backend.voice_tools.integration_executor.connected_ids", _connected
    )
    monkeypatch.setattr("backend.voice_tools._execute", _execute)

    async def _summarise(text, question=""):
        return "Rain falls softly."

    monkeypatch.setattr("backend.routers.agents._summarise", _summarise)

    answer = await ask_agent(db, user, "claude", "write a haiku")

    assert answer == "Rain falls softly."


async def test_run_workflow_picks_the_matching_workflow(db, user, monkeypatch):
    def _connected(_db, _user_id):
        return {"n8n"}

    calls: list[dict] = []

    async def _execute(_db, _user_id, connector_id, operation, params):
        assert connector_id == "n8n"
        if operation == "workflows.list":
            return [{"id": "1", "name": "Nightly report"}, {"id": "2", "name": "Invoices"}]
        calls.append({"operation": operation, "params": params})
        return {"ok": True}

    monkeypatch.setattr(
        "backend.voice_tools.integration_executor.connected_ids", _connected
    )
    monkeypatch.setattr("backend.voice_tools._execute", _execute)

    answer = await run_workflow(db, user, "nightly report")

    assert "Nightly report" in answer
    assert "approval" in answer and not calls


async def test_run_workflow_asks_which_one_when_ambiguous(db, user, monkeypatch):
    def _connected(_db, _user_id):
        return {"n8n"}

    async def _execute(_db, _user_id, connector_id, operation, params):
        return [{"id": "1", "name": "Alpha"}, {"id": "2", "name": "Beta"}]

    monkeypatch.setattr(
        "backend.voice_tools.integration_executor.connected_ids", _connected
    )
    monkeypatch.setattr("backend.voice_tools._execute", _execute)

    answer = await run_workflow(db, user, "run the weekly thing")

    assert "Which workflow" in answer


async def test_tool_steps_are_run_and_answered(db, user, monkeypatch):
    async def _search(query: str) -> str:
        return "sunny"

    monkeypatch.setattr("backend.voice_tools.search_web", _search)

    async def _turn(_payload, _db=None, _user=None):
        return {
            "action": "answer",
            "goal": "weather",
            "spoken": "It is sunny.",
            "question": "",
            "steps": [],
            "confidence": 0.8,
            "source": "llm:test",
        }

    monkeypatch.setattr("backend.routers.voice._llm_agent_turn", _turn)

    payload = AgentTurnRequest(transcript="what is the weather")
    parsed = {
        "action": "plan",
        "goal": "weather",
        "spoken": "",
        "question": "",
        "steps": [{"action": "web_search", "query": "weather"}],
        "confidence": 0.9,
        "source": "llm:test",
    }

    answer = await _run_tools(parsed, payload, db, user)

    assert answer is not None
    assert answer["spoken"] == "It is sunny."
    assert answer["steps"] == []


async def test_tool_steps_are_skipped_without_a_user(db):
    payload = AgentTurnRequest(transcript="hello")
    parsed = {
        "action": "plan",
        "goal": "",
        "spoken": "",
        "question": "",
        "steps": [{"action": "web_search", "query": "x"}],
        "confidence": 0.9,
        "source": "llm:test",
    }

    assert await _run_tools(parsed, payload, None, None) is None


async def test_slack_rejects_failed_auth_before_polling(monkeypatch):
    from backend.watchers.slack_watcher import SlackWatcher

    async def probe(path, params):
        assert path == 'auth.test'
        return {}

    watcher = SlackWatcher('fixture')
    monkeypatch.setattr(watcher, '_api', probe)
    with pytest.raises(ValueError, match='authentication failed'):
        await watcher.start()
    assert not watcher._running and watcher._task is None
