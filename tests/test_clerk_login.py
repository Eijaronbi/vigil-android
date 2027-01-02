from __future__ import annotations

from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.auth import clerk as clerk_auth
from backend.config import settings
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


class _FakeVerifier:
    def __init__(self, principal: clerk_auth.ClerkPrincipal) -> None:
        self.principal = principal

    def verify(self, token: str) -> clerk_auth.ClerkPrincipal:
        if token != "good-token":
            raise clerk_auth.invalid_token()
        return self.principal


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
def clerk_profile(monkeypatch):
    profiles: dict[str, dict[str, Any]] = {}

    def _profile(user_id: str) -> dict[str, Any]:
        return profiles[user_id]

    monkeypatch.setattr("backend.routers.auth._clerk_profile", _profile, raising=True)
    return profiles


@pytest.fixture()
def verifier(monkeypatch):
    holder: dict[str, _FakeVerifier] = {}

    def _install(principal: clerk_auth.ClerkPrincipal) -> None:
        holder["verifier"] = _FakeVerifier(principal)

    monkeypatch.setattr(
        "backend.routers.auth.get_clerk_verifier", lambda: holder["verifier"]
    )
    return _install


def _principal(user_id: str) -> clerk_auth.ClerkPrincipal:
    return clerk_auth.ClerkPrincipal(
        user_id=user_id,
        session_id="sess_test",
        tenant_id=None,
        tenant_slug=None,
        role=None,
    )


def _clerk_user(user_id: str, email: str) -> dict[str, Any]:
    email_id = f"idn_{user_id}"
    return {
        "object": "user",
        "id": user_id,
        "first_name": "Vigil",
        "last_name": "Owner",
        "primary_email_address_id": email_id,
        "image_url": "https://img.clerk.com/test.png",
        "email_addresses": [
            {
                "id": email_id,
                "object": "email_address",
                "email_address": email,
                "verification": {
                    "status": "verified",
                    "strategy": "from_oauth_google",
                },
            }
        ],
    }


def test_clerk_email_prefers_the_primary_address() -> None:
    from backend.routers.auth import _clerk_email

    profile = {
        "primary_email_address_id": "idn_primary",
        "email_addresses": [
            {"id": "idn_other", "email_address": "other@vigil.test"},
            {"id": "idn_primary", "email_address": "Primary@Vigil.test"},
        ],
    }

    assert _clerk_email(profile) == "primary@vigil.test"


def test_clerk_email_is_none_without_addresses() -> None:
    from backend.routers.auth import _clerk_email

    assert _clerk_email({"email_addresses": []}) is None


def test_clerk_login_creates_account_and_returns_vigil_token(
    verifier, clerk_profile
) -> None:
    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "owner@vigil.test")

    response = client.post("/api/auth/clerk", json={"token": "good-token"})

    assert response.status_code == 200
    body = response.json()
    assert body["token"]
    assert body["user"]["auth_method"] == "clerk"
    assert body["user"]["email"] == "owner@vigil.test"


def test_clerk_login_rejects_a_bad_token(verifier, clerk_profile) -> None:
    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "owner@vigil.test")

    response = client.post("/api/auth/clerk", json={"token": "bad-token"})

    assert response.status_code == 401


def test_same_clerk_user_always_maps_to_the_same_account(verifier, clerk_profile) -> None:
    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "owner@vigil.test")

    first = client.post("/api/auth/clerk", json={"token": "good-token"}).json()
    second = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    assert first["user"]["id"] == second["user"]["id"]


def test_two_clerk_users_never_share_an_account(verifier, clerk_profile) -> None:
    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "one@vigil.test")
    first = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    verifier(_principal("user_two"))
    clerk_profile["user_two"] = _clerk_user("user_two", "two@vigil.test")
    second = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    assert first["user"]["id"] != second["user"]["id"]
    assert first["token"] != second["token"]


def test_a_clerk_account_cannot_reach_another_accounts_data(
    verifier, clerk_profile, db
) -> None:
    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "one@vigil.test")
    first = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    verifier(_principal("user_two"))
    clerk_profile["user_two"] = _clerk_user("user_two", "two@vigil.test")
    second = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    client.post(
        "/api/messages",
        headers={"Authorization": f"Bearer {first['token']}"},
        json={
            "source": "telegram",
            "group_name": "Private",
            "sender": "@alice",
            "text": "private note",
        },
    )

    listed = client.get(
        "/api/messages", headers={"Authorization": f"Bearer {second['token']}"}
    )

    assert listed.status_code == 200
    assert "private note" not in listed.text


def test_legacy_account_is_claimed_once_and_loses_its_other_logins(
    verifier, clerk_profile, db
) -> None:
    legacy = User(
        name="Legacy",
        email="legacy@vigil.test",
        password_hash="$2b$12$notarealhashnotarealhashnotarealhashnotarealhashnotareal",
        auth_method="email",
    )
    db.add(legacy)
    db.commit()
    db.refresh(legacy)
    legacy_id = legacy.id

    verifier(_principal("user_legacy"))
    clerk_profile["user_legacy"] = _clerk_user("user_legacy", "legacy@vigil.test")

    response = client.post("/api/auth/clerk", json={"token": "good-token"})

    assert response.status_code == 200
    assert response.json()["user"]["id"] == legacy_id

    db.expire_all()
    claimed = db.query(User).filter(User.id == legacy_id).first()
    assert claimed.clerk_user_id == "user_legacy"
    assert claimed.auth_method == "clerk"
    assert claimed.password_hash is None


def test_legacy_account_cannot_be_claimed_by_a_second_clerk_user(
    verifier, clerk_profile, db
) -> None:
    legacy = User(
        name="Legacy",
        email="legacy@vigil.test",
        password_hash="$2b$12$notarealhashnotarealhashnotarealhashnotarealhashnotareal",
        auth_method="email",
    )
    db.add(legacy)
    db.commit()
    db.refresh(legacy)
    legacy_id = legacy.id

    verifier(_principal("user_one"))
    clerk_profile["user_one"] = _clerk_user("user_one", "legacy@vigil.test")
    first = client.post("/api/auth/clerk", json={"token": "good-token"}).json()
    assert first["user"]["id"] == legacy_id

    verifier(_principal("user_two"))
    clerk_profile["user_two"] = _clerk_user("user_two", "legacy@vigil.test")
    second = client.post("/api/auth/clerk", json={"token": "good-token"}).json()

    assert second["user"]["id"] != legacy_id
    db.expire_all()
    claimed = db.query(User).filter(User.id == legacy_id).first()
    assert claimed.clerk_user_id == "user_one"


def test_clerk_login_requires_a_token(verifier, clerk_profile) -> None:
    verifier(_principal("user_one"))
    response = client.post("/api/auth/clerk", json={})
    assert response.status_code == 422


def test_clerk_verifier_reads_the_instance_jwks(monkeypatch) -> None:
    monkeypatch.setattr(settings, 'clerk_publishable_key', '')
    monkeypatch.setattr(settings, 'clerk_issuer', 'https://clerk.invalid')
    monkeypatch.setattr(settings, 'clerk_jwks_url', '')
    issuer, jwks_url = clerk_auth.clerk_urls(settings)
    assert issuer == "https://clerk.invalid"
    assert jwks_url == issuer + "/.well-known/jwks.json"
