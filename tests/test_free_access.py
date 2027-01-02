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


def test_production_disables_shared_operator(monkeypatch):
    from backend.config import settings
    monkeypatch.setattr(settings, 'env', 'production')
    config = client.get('/api/auth/config').json()
    assert not config['free']['enabled']
    assert 'free' not in config['methods_order']
    assert client.post('/api/auth/free', json={}).status_code == 403
    with TestSessionLocal() as db:
        assert db.query(User).count() == 0


def test_email_argon2id_and_wrong_password():
    login = {'email': 'test@example.org', 'password': 'valid test password'}
    response = client.post('/api/auth/register', json={**login, 'name': 'Tester'})
    assert response.status_code == 200
    with TestSessionLocal() as db:
        assert db.query(User).one().password_hash.startswith('$argon2id$')
    assert client.post('/api/auth/login', json=login).status_code == 200
    assert client.post('/api/auth/login', json={**login, 'password': 'wrong'}).status_code == 401


def test_legacy_bcrypt_upgrades_only_on_success():
    import bcrypt
    login = {'email': 'test@example.org', 'password': 'valid test password'}
    old = bcrypt.hashpw(login['password'].encode(), bcrypt.gensalt(rounds=4)).decode()
    with TestSessionLocal() as db:
        db.add(User(name='Tester', email=login['email'], password_hash=old))
        db.commit()
    assert client.post('/api/auth/login', json={**login, 'password': 'wrong'}).status_code == 401
    with TestSessionLocal() as db:
        assert db.query(User).one().password_hash == old
    assert client.post('/api/auth/login', json=login).status_code == 200
    with TestSessionLocal() as db:
        assert db.query(User).one().password_hash.startswith('$argon2id$')
