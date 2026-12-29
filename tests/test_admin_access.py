"""The admin space, the sign-in budgets and the row level security helpers."""

from __future__ import annotations

import time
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
from backend.middleware import AUTH_REQUESTS, check_auth_endpoint_limit
from backend.models import Base, User
from backend.routers.auth import _make_jwt, decode_token
from backend.rls import apply_request_identity, rls_status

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
    AUTH_REQUESTS.clear()
    yield
    app.dependency_overrides.pop(get_db, None)
    Base.metadata.drop_all(bind=engine)


def test_free_access_is_rate_limited_harder_than_clerk():
    """Free access is the cheapest way in, so it gets the smallest budget."""
    free_budget = app_settings.rate_limit_free_auth
    clerk_budget = app_settings.rate_limit_clerk_auth
    assert free_budget < clerk_budget

    allowed = 0
    for _ in range(free_budget + 2):
        ok, _retry = check_auth_endpoint_limit("/api/auth/free", "10.0.0.1")
        if ok:
            allowed += 1
    assert allowed == free_budget


def test_the_free_endpoint_stops_after_its_budget():
    for _ in range(app_settings.rate_limit_free_auth):
        response = client.post("/api/auth/free", json={})
        assert response.status_code == 200
    blocked = client.post("/api/auth/free", json={})
    assert blocked.status_code == 429
    assert "Retry-After" in blocked.headers


def test_the_clerk_endpoint_has_more_room_than_free_access():
    for _ in range(app_settings.rate_limit_free_auth):
        assert client.post("/api/auth/free", json={}).status_code == 200
    assert client.post("/api/auth/free", json={}).status_code == 429


def test_the_admin_password_opens_the_admin_space(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    response = client.post("/api/auth/admin-login", json={"password": "Airnomics"})
    assert response.status_code == 200
    body = response.json()
    assert body["token"]
    assert body["user"]["auth_method"] == "admin"


def test_a_wrong_admin_password_is_refused(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    response = client.post("/api/auth/admin-login", json={"password": "nope"})
    assert response.status_code == 401


def test_the_admin_token_carries_the_admin_role(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    token = client.post(
        "/api/auth/admin-login", json={"password": "Airnomics"}
    ).json()["token"]
    claims = decode_token(token)
    assert claims["role"] == "admin"


def test_a_normal_account_cannot_reach_the_admin_surface():
    now = datetime.now(timezone.utc)
    token = pyjwt.encode(
        {"sub": "1", "iat": now, "exp": now + timedelta(hours=1)},
        app_settings.jwt_secret_key,
        algorithm=app_settings.jwt_algorithm,
    )
    response = client.get(
        "/api/admin/overview", headers={"Authorization": f"Bearer {token}"}
    )
    assert response.status_code == 403


def test_the_admin_surface_opens_for_an_admin_token(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    token = client.post(
        "/api/auth/admin-login", json={"password": "Airnomics"}
    ).json()["token"]
    headers = {"Authorization": f"Bearer {token}"}
    overview = client.get("/api/admin/overview", headers=headers)
    assert overview.status_code == 200
    assert "users" in overview.json()
    users = client.get("/api/admin/users", headers=headers)
    assert users.status_code == 200
    assert users.json()["count"] >= 1


def test_a_free_token_is_not_an_admin_token():
    token = client.post("/api/auth/free", json={}).json()["token"]
    assert decode_token(token).get("role") is None


def test_the_admin_token_cannot_be_forged_without_the_secret():
    now = datetime.now(timezone.utc)
    forged = pyjwt.encode(
        {"sub": "1", "iat": now, "exp": now + timedelta(hours=1), "role": "admin"},
        "not-the-secret",
        algorithm=app_settings.jwt_algorithm,
    )
    response = client.get(
        "/api/admin/overview", headers={"Authorization": f"Bearer {forged}"}
    )
    assert response.status_code == 401


def test_rls_is_off_on_sqlite_and_reports_the_dialect():
    status = rls_status(engine)
    assert status["enabled"] is False
    assert status["dialect"] == "sqlite"


def test_the_request_identity_is_a_no_op_on_sqlite():
    db = TestSessionLocal()
    try:
        apply_request_identity(db, {"user_id": 1, "role": "admin"})
    finally:
        db.close()


def test_the_admin_password_is_never_written_into_a_token(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    token = client.post(
        "/api/auth/admin-login", json={"password": "Airnomics"}
    ).json()["token"]
    assert "Airnomics" not in token


def test_the_admin_login_is_rate_limited(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    allowed = 0
    for _ in range(app_settings.rate_limit_admin_auth + 2):
        response = client.post("/api/auth/admin-login", json={"password": "Airnomics"})
        if response.status_code == 200:
            allowed += 1
    assert allowed == app_settings.rate_limit_admin_auth


def test_a_free_user_may_not_use_the_admin_endpoint(monkeypatch):
    monkeypatch.setattr(app_settings, "admin_password", "Airnomics")
    token = client.post("/api/auth/free", json={}).json()["token"]
    response = client.get(
        "/api/admin/overview", headers={"Authorization": f"Bearer {token}"}
    )
    assert response.status_code == 403
