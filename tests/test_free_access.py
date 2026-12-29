from __future__ import annotations

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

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
def setup_db():
    Base.metadata.create_all(bind=engine)
    app.dependency_overrides[get_db] = override_get_db
    yield
    app.dependency_overrides.pop(get_db, None)
    Base.metadata.drop_all(bind=engine)


def test_free_login_needs_no_account_and_returns_a_token():
    response = client.post("/api/auth/free", json={})
    assert response.status_code == 200
    body = response.json()
    assert body["token"]
    assert body["user"]["auth_method"] == "free"
    assert body["user"]["name"] == "Operator"


def test_free_login_keeps_the_same_operator():
    first = client.post("/api/auth/free", json={}).json()
    second = client.post("/api/auth/free", json={}).json()
    assert first["user"]["id"] == second["user"]["id"]


def test_free_token_reaches_protected_routes():
    token = client.post("/api/auth/free", json={}).json()["token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200
    assert me.json()["auth_method"] == "free"


def test_auth_config_exposes_free_access():
    config = client.get("/api/auth/config").json()
    assert config["free"]["enabled"] is True
    assert config["methods_order"][0] == "free"


def test_free_login_touches_no_external_service(monkeypatch):
    import httpx

    def _boom(*args, **kwargs):
        raise AssertionError("free access must not call out")

    monkeypatch.setattr(httpx, "get", _boom)
    monkeypatch.setattr(httpx, "post", _boom)
    response = client.post("/api/auth/free", json={})
    assert response.status_code == 200
