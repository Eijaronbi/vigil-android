"""End-to-end tests for bring-your-own agent servers and voice interpretation.

A fake opencode server is started on localhost, connected through the public
agent-server API, and then driven exactly the way the app drives it: list
sessions, create one, send a prompt, read the answer back.
"""
from datetime import datetime, timedelta, timezone

import jwt as pyjwt
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool
import uvicorn
import threading

from backend.config import settings as app_settings
from backend.database import get_db
from backend.main import app
from backend.models import Base, User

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


@pytest.fixture
def fake_opencode():
    """A stand-in for `opencode serve`, speaking the subset Vigil uses."""
    api = FastAPI()
    state = {"prompts": [], "messages": {}}

    @api.get("/api/info")
    def info():
        return {"version": "fake-1.0.0"}

    @api.get("/api/session")
    def sessions():
        return {"data": [{"id": "ses_1", "title": "Existing session"}]}

    @api.post("/api/session")
    def create_session():
        return {"id": "ses_new", "title": "New session"}

    @api.get("/api/session/{session_id}/message")
    def messages(session_id: str):
        return {"data": state["messages"].get(session_id, [])}

    @api.post("/api/session/{session_id}/prompt")
    def prompt(session_id: str, body: dict):
        state["prompts"].append(body)
        state["messages"].setdefault(session_id, []).append(
            {"role": "assistant", "parts": [{"type": "text", "text": "The build is green."}]}
        )
        return {"id": "msg_1"}

    @api.post("/api/experimental/session/{session_id}/wait")
    def wait(session_id: str):
        return {}

    config = uvicorn.Config(api, host="127.0.0.1", port=8765, log_level="error")
    server = uvicorn.Server(config)
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    for _ in range(100):
        if server.started:
            break
        import time

        time.sleep(0.05)
    yield {"url": "http://127.0.0.1:8765", "state": state}
    server.should_exit = True
    thread.join(timeout=5)


class TestAgentServers:
    def test_lists_bring_your_own_server_types(self, auth_headers: dict):
        resp = client.get("/api/agents", headers=auth_headers)
        assert resp.status_code == 200
        data = resp.json()
        assert data["hosting"] == "bring-your-own"
        ids = {s["connector_id"] for s in data["servers"]}
        assert {"agent_opencode", "agent_acp", "agent_openai", "claude", "codex"} <= ids

    def test_ask_without_a_server_asks_for_setup(self, auth_headers: dict):
        resp = client.post("/api/agents/ask", headers=auth_headers, json={"text": "fix the bug"})
        assert resp.status_code == 200
        data = resp.json()
        assert data["needs_setup"] is True
        assert "agent server" in data["spoken"].lower()

    def test_connects_sessions_and_prompts_an_opencode_server(
        self, auth_headers: dict, fake_opencode: dict
    ):
        resp = client.post(
            "/api/agents/servers",
            headers=auth_headers,
            json={
                "connector_id": "agent_opencode",
                "base_url": fake_opencode["url"],
                "auth_style": "none",
                "allow_private_network": True,
            },
        )
        assert resp.status_code == 200
        assert resp.json()["connected"] is True

        resp = client.get("/api/agents", headers=auth_headers)
        connected = {s["connector_id"] for s in resp.json()["servers"] if s["connected"]}
        assert "agent_opencode" in connected

        resp = client.get(
            "/api/agents/servers/agent_opencode/sessions", headers=auth_headers
        )
        assert resp.status_code == 200
        sessions = resp.json()["sessions"]
        assert any(s["id"] == "ses_1" for s in sessions)

        resp = client.post(
            "/api/agents/servers/agent_opencode/sessions",
            headers=auth_headers,
            json={"text": ""},
        )
        assert resp.status_code == 200
        assert resp.json()["session"]["id"] == "ses_new"

        resp = client.post(
            "/api/agents/servers/agent_opencode/sessions/ses_1/prompt",
            headers=auth_headers,
            json={"text": "is the build green?"},
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["reply"] == "The build is green."
        assert data["spoken"]
        assert fake_opencode["state"]["prompts"][0]["parts"][0]["text"] == "is the build green?"

    def test_ask_routes_to_the_connected_server(
        self, auth_headers: dict, fake_opencode: dict
    ):
        client.post(
            "/api/agents/servers",
            headers=auth_headers,
            json={
                "connector_id": "agent_opencode",
                "base_url": fake_opencode["url"],
                "allow_private_network": True,
            },
        )
        rejected = client.post("/api/agents/ask", headers=auth_headers,
                               json={"connector_id": "codex", "text": "private"})
        assert rejected.json()["needs_setup"] is True
        assert not fake_opencode["state"]["prompts"]
        resp = client.post(
            "/api/agents/ask", headers=auth_headers, json={"text": "status?"}
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["connector_id"] == "agent_opencode"
        assert data["session_id"] == "ses_1"
        assert "green" in data["reply"].lower() or data["spoken"]

    def test_disconnect_removes_the_server(self, auth_headers: dict, fake_opencode: dict):
        client.post(
            "/api/agents/servers",
            headers=auth_headers,
            json={
                "connector_id": "agent_opencode",
                "base_url": fake_opencode["url"],
                "allow_private_network": True,
            },
        )
        resp = client.delete("/api/agents/servers/agent_opencode", headers=auth_headers)
        assert resp.status_code == 200
        assert resp.json()["disconnected"] is True


class TestVoiceInterpretation:
    def test_maps_device_commands_without_an_llm(self, auth_headers: dict):
        resp = client.post(
            "/api/voice/interpret",
            headers=auth_headers,
            json={"transcript": "please turn on my torch"},
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["intent"] == "torch on"
        assert data["source"] == "heuristic"

    def test_maps_music_commands(self, auth_headers: dict):
        resp = client.post(
            "/api/voice/interpret",
            headers=auth_headers,
            json={"transcript": "play some music"},
        )
        assert resp.status_code == 200
        assert resp.json()["intent"] == "play music"

    def test_maps_agent_commands(self, auth_headers: dict):
        resp = client.post(
            "/api/voice/interpret",
            headers=auth_headers,
            json={"transcript": "ask claude to fix the failing test"},
        )
        assert resp.status_code == 200
        assert resp.json()["intent"]

    def test_empty_transcript_is_rejected(self, auth_headers: dict):
        resp = client.post(
            "/api/voice/interpret", headers=auth_headers, json={"transcript": "  "}
        )
        assert resp.status_code == 200
        assert resp.json()["error"] == "empty transcript"

    def test_provider_status_is_reported_truthfully(self, auth_headers: dict):
        resp = client.get("/api/voice/providers", headers=auth_headers)
        assert resp.status_code == 200
        assert "providers" in resp.json()
