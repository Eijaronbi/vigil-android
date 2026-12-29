"""A signed in user may only see and touch their own data.

Two accounts are made here, and every route that holds personal data is
asked the same question: can the first account read or change what belongs to
the second one? The answer must always be no.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

import jwt as pyjwt
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.config import settings as app_settings
from backend.database import get_db
from backend.main import app
from backend.models import (
    Base,
    CallMessage,
    ExpectedMessage,
    Group,
    Message,
    MonitorTarget,
    Rule,
    User,
    Webhook,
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
def setup_db():
    Base.metadata.create_all(bind=engine)
    app.dependency_overrides[get_db] = override_get_db
    yield
    app.dependency_overrides.pop(get_db, None)
    Base.metadata.drop_all(bind=engine)


def _token(user: User, role: str | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user.id),
        "iat": now,
        "exp": now + timedelta(hours=1),
    }
    if role:
        payload["role"] = role
    return pyjwt.encode(
        payload, app_settings.jwt_secret_key, algorithm=app_settings.jwt_algorithm
    )


@pytest.fixture()
def db():
    session = TestSessionLocal()
    try:
        yield session
    finally:
        session.close()


@pytest.fixture()
def accounts(db):
    alice = User(name="Alice", email="alice@example.com", auth_method="email")
    bob = User(name="Bob", email="bob@example.com", auth_method="email")
    db.add_all([alice, bob])
    db.commit()
    db.refresh(alice)
    db.refresh(bob)

    alice_group = Group(
        user_id=alice.id,
        source="whatsapp",
        name="Alice Group",
        external_id="alice-ext",
    )
    bob_group = Group(
        user_id=bob.id,
        source="whatsapp",
        name="Bob Group",
        external_id="bob-ext",
    )
    db.add_all([alice_group, bob_group])
    db.commit()
    db.refresh(alice_group)
    db.refresh(bob_group)

    alice_rule = Rule(group_id=alice_group.id, rule_type="keyword", value="secret")
    bob_rule = Rule(group_id=bob_group.id, rule_type="keyword", value="secret")
    db.add_all([alice_rule, bob_rule])
    db.commit()

    alice_message = Message(
        group_id=alice_group.id,
        source="whatsapp",
        sender="Alice Friend",
        text="Alice private message",
        timestamp=datetime.now(timezone.utc),
        importance_score=9,
    )
    bob_message = Message(
        group_id=bob_group.id,
        source="whatsapp",
        sender="Bob Friend",
        text="Bob private message",
        timestamp=datetime.now(timezone.utc),
        importance_score=9,
    )
    db.add_all([alice_message, bob_message])
    db.commit()

    alice_target = MonitorTarget(
        user_id=alice.id,
        source="whatsapp",
        target_type="contact",
        target_id="Alice Friend",
        label="Alice Friend",
        enabled=True,
    )
    bob_target = MonitorTarget(
        user_id=bob.id,
        source="whatsapp",
        target_type="contact",
        target_id="Bob Friend",
        label="Bob Friend",
        enabled=True,
    )
    db.add_all([alice_target, bob_target])
    db.commit()
    db.refresh(alice_target)
    db.refresh(bob_target)

    alice_expected = ExpectedMessage(
        user_id=alice.id,
        platform="whatsapp",
        contact="Alice Friend",
        keywords="invoice",
        enabled=True,
    )
    bob_expected = ExpectedMessage(
        user_id=bob.id,
        platform="whatsapp",
        contact="Bob Friend",
        keywords="invoice",
        enabled=True,
    )
    db.add_all([alice_expected, bob_expected])
    db.commit()
    db.refresh(alice_expected)
    db.refresh(bob_expected)

    alice_webhook = Webhook(
        user_id=alice.id,
        name="Alice Hook",
        url="https://example.com/alice",
        events="*",
        enabled=True,
    )
    bob_webhook = Webhook(
        user_id=bob.id,
        name="Bob Hook",
        url="https://example.com/bob",
        events="*",
        enabled=True,
    )
    db.add_all([alice_webhook, bob_webhook])
    db.commit()
    db.refresh(alice_webhook)
    db.refresh(bob_webhook)

    alice_call = CallMessage(
        user_id=alice.id,
        caller="Alice Caller",
        phone="+10000000001",
        text="Alice voicemail",
    )
    bob_call = CallMessage(
        user_id=bob.id,
        caller="Bob Caller",
        phone="+10000000002",
        text="Bob voicemail",
    )
    db.add_all([alice_call, bob_call])
    db.commit()
    db.refresh(alice_call)
    db.refresh(bob_call)

    return {
        "alice": alice,
        "bob": bob,
        "alice_group": alice_group,
        "bob_group": bob_group,
        "alice_rule": alice_rule,
        "bob_rule": bob_rule,
        "alice_message": alice_message,
        "bob_message": bob_message,
        "alice_target": alice_target,
        "bob_target": bob_target,
        "alice_expected": alice_expected,
        "bob_expected": bob_expected,
        "alice_webhook": alice_webhook,
        "bob_webhook": bob_webhook,
        "alice_call": alice_call,
        "bob_call": bob_call,
    }


def _headers(user: User) -> dict:
    return {"Authorization": f"Bearer {_token(user)}"}


def test_groups_are_private(accounts):
    alice = _headers(accounts["alice"])
    body = client.get("/api/groups", headers=alice).json()
    names = [g["name"] for g in body]
    assert "Alice Group" in names
    assert "Bob Group" not in names


def test_messages_are_private(accounts):
    alice = _headers(accounts["alice"])
    body = client.get("/api/messages", headers=alice).json()
    texts = [m["text"] for m in body]
    assert "Alice private message" in texts
    assert "Bob private message" not in texts


def test_a_group_from_another_account_cannot_be_deleted(accounts):
    alice = _headers(accounts["alice"])
    response = client.delete(
        f"/api/groups/{accounts['bob_group'].id}", headers=alice
    )
    assert response.status_code == 404
    db = TestSessionLocal()
    try:
        assert db.query(Group).filter(Group.id == accounts["bob_group"].id).first()
    finally:
        db.close()


def test_a_group_from_another_account_cannot_be_changed(accounts):
    alice = _headers(accounts["alice"])
    response = client.patch(
        f"/api/groups/{accounts['bob_group'].id}", headers=alice, json={"name": "stolen"}
    )
    assert response.status_code == 404
    db = TestSessionLocal()
    try:
        group = db.query(Group).filter(Group.id == accounts["bob_group"].id).first()
        assert group.name == "Bob Group"
    finally:
        db.close()


def test_a_rule_from_another_account_cannot_be_deleted(accounts):
    alice = _headers(accounts["alice"])
    response = client.delete(
        f"/api/rules/{accounts['bob_rule'].id}", headers=alice
    )
    assert response.status_code == 404
    db = TestSessionLocal()
    try:
        assert db.query(Rule).filter(Rule.id == accounts["bob_rule"].id).first()
    finally:
        db.close()


def test_a_target_from_another_account_cannot_be_changed(accounts):
    alice = _headers(accounts["alice"])
    response = client.put(
        f"/api/targets/{accounts['bob_target'].id}",
        headers=alice,
        json={"enabled": False},
    )
    assert response.status_code == 404


def test_an_expected_message_from_another_account_cannot_be_read(accounts):
    alice = _headers(accounts["alice"])
    body = client.get("/api/expected", headers=alice).json()
    contacts = [e.get("contact") for e in body.get("expected", [])]
    assert "Alice Friend" in contacts
    assert "Bob Friend" not in contacts


def test_a_webhook_from_another_account_cannot_be_read(accounts):
    alice = _headers(accounts["alice"])
    body = client.get("/api/webhooks", headers=alice).json()
    names = [w["name"] for w in body.get("webhooks", [])]
    assert "Alice Hook" in names
    assert "Bob Hook" not in names


def test_call_messages_are_private(accounts):
    alice = _headers(accounts["alice"])
    body = client.get("/api/call-messages", headers=alice).json()
    callers = [c.get("caller") for c in body]
    assert "Alice Caller" in callers
    assert "Bob Caller" not in callers


def test_the_dashboard_only_counts_your_own_messages(accounts):
    alice = _headers(accounts["alice"])
    stats = client.get("/api/dashboard/stats", headers=alice).json()
    assert stats.get("total_messages") == 1


def test_a_foreign_token_cannot_be_reused_for_another_account(accounts):
    """A token minted for one account must not read another account's data."""
    alice_token = _token(accounts["alice"])
    headers = {"Authorization": f"Bearer {alice_token}"}
    body = client.get("/api/groups", headers=headers).json()
    assert all(g["name"] != "Bob Group" for g in body)


def test_a_tampered_token_is_refused(accounts):
    token = _token(accounts["alice"])
    tampered = token[:-3] + ("aaa" if not token.endswith("aaa") else "bbb")
    response = client.get(
        "/api/groups", headers={"Authorization": f"Bearer {tampered}"}
    )
    assert response.status_code == 401


def test_the_admin_surface_is_closed_to_a_normal_account(accounts):
    response = client.get("/api/admin/overview", headers=_headers(accounts["alice"]))
    assert response.status_code == 403
