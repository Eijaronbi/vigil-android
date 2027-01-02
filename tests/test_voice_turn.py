"""Tests for the LLM-driven agent turn endpoint.

The endpoint turns what the user said plus what the phone can see into one of
three things: a plan of device steps, a clarifying question, or a spoken answer.
These tests cover the parser, the prompt builder, and the HTTP contract
including the provider fallback path.
"""
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

import httpx
import jwt as pyjwt
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from backend.config import settings as app_settings
from backend.database import get_db
from backend.main import app
from backend.models import Base, User
from backend.voice_agent import (
    build_agent_prompt,
    parse_agent_reply,
)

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
def use_this_database():
    previous = app.dependency_overrides.get(get_db)
    app.dependency_overrides[get_db] = override_get_db
    yield
    if previous is not None:
        app.dependency_overrides[get_db] = previous
    else:
        app.dependency_overrides.pop(get_db, None)


@pytest.fixture(autouse=True)
def setup_db():
    Base.metadata.create_all(bind=engine)
    yield
    Base.metadata.drop_all(bind=engine)


@pytest.fixture
def db(setup_db):
    db = TestSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture
def user(db: Session) -> User:
    u = User(name="Agent Tester", email="agent@example.com")
    db.add(u)
    db.commit()
    db.refresh(u)
    return u


@pytest.fixture
def auth_headers(user: User) -> dict:
    now = datetime.now(timezone.utc)
    payload = {"sub": str(user.id), "iat": now, "exp": now + timedelta(hours=1)}
    token = pyjwt.encode(payload, app_settings.jwt_secret_key, algorithm=app_settings.jwt_algorithm)
    return {"Authorization": f"Bearer {token}"}


class TestParseAgentReply:
    def test_parses_a_plan(self):
        reply = (
            '{"action":"plan","goal":"message David","spoken":"Opening WhatsApp.",'
            '"steps":[{"action":"open_app","label":"WhatsApp"},'
            '{"action":"search_contact","query":"David Paul"}],"confidence":0.8}'
        )
        parsed = parse_agent_reply(reply)
        assert parsed is not None
        assert parsed["action"] == "plan"
        assert parsed["goal"] == "message David"
        assert len(parsed["steps"]) == 2
        assert parsed["steps"][0]["action"] == "open_app"
        assert parsed["steps"][0]["label"] == "WhatsApp"
        assert parsed["steps"][1]["query"] == "David Paul"
        assert parsed["confidence"] == pytest.approx(0.8)

    def test_parses_a_clarification(self):
        reply = (
            '{"action":"clarify","goal":"message someone","spoken":"Which contact?",'
            '"question":"Which contact should I message?","steps":[],"confidence":0.4}'
        )
        parsed = parse_agent_reply(reply)
        assert parsed is not None
        assert parsed["action"] == "clarify"
        assert parsed["question"] == "Which contact should I message?"

    def test_clarify_without_question_is_rejected(self):
        assert parse_agent_reply('{"action":"clarify","spoken":"hmm"}') is None

    def test_plan_without_steps_is_rejected(self):
        assert parse_agent_reply('{"action":"plan","spoken":"doing it","steps":[]}') is None

    def test_unknown_action_is_rejected(self):
        assert parse_agent_reply('{"action":"destroy","steps":[]}') is None

    def test_invalid_step_is_dropped_but_valid_steps_survive(self):
        reply = (
            '{"action":"plan","spoken":"going","steps":['
            '{"action":"open_app","label":"WhatsApp"},'
            '{"action":"launch_missiles"},'
            '{"action":"tap","target":"Search"}],"confidence":0.7}'
        )
        parsed = parse_agent_reply(reply)
        assert parsed is not None
        assert [s["action"] for s in parsed["steps"]] == ["open_app", "tap"]

    def test_step_missing_its_field_is_dropped(self):
        reply = (
            '{"action":"plan","spoken":"going","steps":['
            '{"action":"open_app"},'
            '{"action":"tap","target":"Search"}]}'
        )
        parsed = parse_agent_reply(reply)
        assert parsed is not None
        assert [s["action"] for s in parsed["steps"]] == ["tap"]

    def test_non_json_is_rejected(self):
        assert parse_agent_reply("Sure! Here is what I would do.") is None

    def test_confidence_is_clamped(self):
        parsed = parse_agent_reply(
            '{"action":"plan","spoken":"ok","steps":[{"action":"read_screen"}],"confidence":9}'
        )
        assert parsed is not None
        assert parsed["confidence"] == 1.0


class TestBuildAgentPrompt:
    def test_prompt_carries_the_screen_and_the_goal(self):
        prompt = build_agent_prompt({
            "transcript": "tell david paul good morning",
            "goal": "message David Paul",
            "screen_text": "WhatsApp chat",
            "screen_nodes": [
                {"text": "Search", "clickable": True},
                {"text": "", "desc": "Message box", "editable": True},
            ],
            "apps": [{"label": "WhatsApp"}, {"label": "Settings"}],
            "contacts": [{"name": "David Paul", "number": "+15551234567"}],
            "mode": "start",
        })
        assert "tell david paul good morning" in prompt
        assert "message David Paul" in prompt
        assert "WhatsApp chat" in prompt
        assert "Search (clickable)" in prompt
        assert "Message box (editable)" in prompt
        assert "WhatsApp" in prompt
        assert "David Paul (+15551234567)" in prompt

    def test_prompt_marks_the_continue_mode(self):
        prompt = build_agent_prompt({
            "transcript": "continue",
            "mode": "continue",
            "executed": [{"action": "open_app", "label": "WhatsApp", "ok": True}],
        })
        assert "did not finish" in prompt
        assert "open_app" in prompt

    def test_prompt_states_when_nothing_is_visible(self):
        prompt = build_agent_prompt({"transcript": "hello"})
        assert "Elements on screen: none visible" in prompt
        assert "Contacts found: none" in prompt


class TestAgentTurnEndpoint:
    @pytest.fixture(autouse=True)
    def provider(self, monkeypatch):
        # Exercise HTTP success and failure even without a developer .env.
        monkeypatch.setattr('backend.routers.voice._providers', lambda: [{
            'name': 'fixture', 'model': 'fixture', 'api_key': '',
            'base_url': 'https://voice.invalid',
        }])

    def test_requires_auth(self):
        resp = client.post("/api/voice/turn", json={"transcript": "hello"})
        assert resp.status_code in (401, 403)

    def test_empty_transcript_is_rejected(self, auth_headers: dict):
        resp = client.post("/api/voice/turn", json={"transcript": "  "}, headers=auth_headers)
        assert resp.status_code == 200
        assert resp.json()["error"] == "empty transcript"

    def test_returns_the_plan_from_the_provider(self, auth_headers: dict):
        reply = {
            "action": "plan",
            "goal": "message David",
            "spoken": "Opening WhatsApp and looking for David.",
            "question": "",
            "steps": [
                {"action": "open_app", "label": "WhatsApp"},
                {"action": "search_contact", "query": "David Paul"},
            ],
            "confidence": 0.86,
        }
        with patch("httpx.AsyncClient.post") as post:
            post.return_value = httpx.Response(
                200,
                json={"choices": [{"message": {"content": __import__("json").dumps(reply)}}]},
            )
            resp = client.post(
                "/api/voice/turn",
                json={
                    "transcript": "tell david paul good morning",
                    "apps": [{"label": "WhatsApp"}],
                },
                headers=auth_headers,
            )
        assert resp.status_code == 200
        data = resp.json()
        assert data["action"] == "plan"
        assert data["goal"] == "message David"
        assert len(data["steps"]) == 2
        assert data["steps"][0]["label"] == "WhatsApp"
        assert data["source"].startswith("llm:")

    def test_falls_back_to_a_clarification_when_the_provider_fails(self, auth_headers: dict):
        with patch("httpx.AsyncClient.post") as post:
            post.return_value = httpx.Response(500, text="upstream down")
            resp = client.post(
                "/api/voice/turn",
                json={"transcript": "do the thing"},
                headers=auth_headers,
            )
        assert resp.status_code == 200
        data = resp.json()
        post.assert_awaited_once()
        assert data["action"] == "clarify"
        assert data["source"] == "none"
        assert data["error"]
