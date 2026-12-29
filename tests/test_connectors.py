from __future__ import annotations

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.database import get_db
from backend.main import app
from backend.models import Base, Group, Message, User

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
    account = User(
        name="Voice User",
        email="voice@vigil.test",
        telegram_bot_token="telegram-token",
        telegram_chat_id="12345",
    )
    db.add(account)
    db.commit()
    db.refresh(account)
    return account


@pytest.fixture()
def auth_headers(user):
    from backend.routers.auth import _make_jwt

    token = _make_jwt(user.id)
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def bridge(monkeypatch):
    state: dict[str, object] = {
        "status": {"state": "linked", "linked": True, "chats": 2},
        "chats": {"chats": [{"id": "1@s.whatsapp.net", "name": "David"}]},
        "messages": {"messages": [{"text": "on my way"}]},
        "send": {"ok": True, "to": "1@s.whatsapp.net"},
    }

    async def _status(user_id: int):
        return state["status"]

    async def _post(path: str, user_id: int, payload: dict):
        key = path.strip("/")
        return state.get(key, {})

    monkeypatch.setattr("backend.routers.connectors._bridge_status", _status)
    monkeypatch.setattr("backend.routers.connectors._bridge_post", _post)
    return state


def test_connectors_list_reports_linked_apps(auth_headers, bridge, user):
    response = client.get("/api/connectors", headers=auth_headers)

    assert response.status_code == 200
    apps = {c["source"]: c for c in response.json()["connectors"]}
    assert apps["whatsapp"]["linked"] is True
    # A bot token alone is not a live bot: the watcher has to run.
    assert apps["telegram"]["linked"] is False
    assert apps["telegram"]["state"] == "configured"


def test_a_running_telegram_watcher_is_reported_as_live(auth_headers, user):
    from backend.routers.sources import user_telegram_watchers

    user_telegram_watchers[user.id] = {
        "running": True,
        "username": "Vigil_watch_bot",
    }
    try:
        response = client.get("/api/connectors", headers=auth_headers)
        assert response.status_code == 200
        apps = {c["source"]: c for c in response.json()["connectors"]}
        assert apps["telegram"]["linked"] is True
        assert apps["telegram"]["state"] == "linked"
        assert apps["telegram"]["bot_username"] == "Vigil_watch_bot"
        assert apps["telegram"]["bot_url"] == "https://t.me/Vigil_watch_bot"
    finally:
        user_telegram_watchers.pop(user.id, None)


def test_whatsapp_chats_come_from_the_bridge(auth_headers, bridge):
    response = client.get("/api/connectors/whatsapp/chats", headers=auth_headers)

    assert response.status_code == 200
    assert response.json()["chats"][0]["name"] == "David"


def test_whatsapp_messages_come_from_the_bridge(auth_headers, bridge):
    response = client.get(
        "/api/connectors/whatsapp/messages",
        headers=auth_headers,
        params={"chat": "David", "limit": 5},
    )

    assert response.status_code == 200
    assert response.json()["messages"][0]["text"] == "on my way"


def test_whatsapp_send_fails_loudly_when_the_bridge_errors(auth_headers, bridge):
    bridge["send"] = {"error": "unknown chat: nobody"}

    response = client.post(
        "/api/connectors/whatsapp/send",
        headers=auth_headers,
        json={"chat": "nobody", "text": "hi"},
    )

    assert response.status_code == 502
    assert "unknown chat" in response.json()["detail"]


def test_telegram_chats_and_messages_come_from_stored_messages(
    auth_headers, user, db
):
    group = Group(
        user_id=user.id,
        source="telegram",
        name="Family",
        external_id="-100123",
    )
    db.add(group)
    db.commit()
    db.refresh(group)
    from datetime import datetime, timezone

    db.add(
        Message(
            group_id=group.id,
            source="telegram",
            sender="mum",
            text="dinner at seven",
            timestamp=datetime.now(timezone.utc),
        )
    )
    db.commit()

    chats = client.get("/api/connectors/telegram/chats", headers=auth_headers)
    messages = client.get(
        "/api/connectors/telegram/messages",
        headers=auth_headers,
        params={"chat": "Family"},
    )

    assert chats.status_code == 200
    assert chats.json()["chats"][0]["name"] == "Family"
    assert messages.status_code == 200
    assert messages.json()["messages"][0]["text"] == "dinner at seven"


def test_telegram_send_requires_a_known_chat(auth_headers, user, db):
    response = client.post(
        "/api/connectors/telegram/send",
        headers=auth_headers,
        json={"chat": "nobody at all", "text": "hi"},
    )

    assert response.status_code == 404


def test_unknown_connector_is_rejected(auth_headers, bridge):
    response = client.get("/api/connectors/myspace/chats", headers=auth_headers)
    assert response.status_code == 404


def test_send_requires_a_message(auth_headers, bridge):
    response = client.post(
        "/api/connectors/whatsapp/send",
        headers=auth_headers,
        json={"chat": "David", "text": "  "},
    )
    assert response.status_code == 400


def test_connector_routes_need_auth(bridge):
    response = client.get("/api/connectors")
    assert response.status_code in (401, 403)
