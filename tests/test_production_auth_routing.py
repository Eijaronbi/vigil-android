from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient
from jwt.jwks_client import PyJWKClient

from backend.config import settings
from backend.main import app

ISSUER = "https://clerk.vigil.test"
JWKS_URL = f"{ISSUER}/.well-known/jwks.json"
AUTHORIZED_PARTY = "https://app.vigil.test"
_PRIVATE_KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
_PUBLIC_JWK = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(_PRIVATE_KEY.public_key()))
_PUBLIC_JWK.update({"kid": "vigil-test-key", "use": "sig", "alg": "RS256"})


def _token(**overrides) -> str:
    now = datetime.now(UTC)
    claims = {
        "sub": "user_vigil_1",
        "sid": "sess_vigil_1",
        "iss": ISSUER,
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(minutes=5)).timestamp()),
        "azp": AUTHORIZED_PARTY,
        "org_id": "org_vigil_alpha",
        "org_role": "org:admin",
        "org_slug": "alpha",
    }
    claims.update(overrides)
    claims = {key: value for key, value in claims.items() if value is not None}
    return jwt.encode(
        claims,
        _PRIVATE_KEY,
        algorithm="RS256",
        headers={"kid": "vigil-test-key"},
    )


@pytest.fixture(autouse=True)
def clerk_test_jwks(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(PyJWKClient, "fetch_data", lambda _self: {"keys": [_PUBLIC_JWK]})
    object.__setattr__(settings, "clerk_jwks_url", JWKS_URL)
    object.__setattr__(settings, "clerk_issuer", ISSUER)
    object.__setattr__(settings, "clerk_authorized_parties", AUTHORIZED_PARTY)


@pytest.fixture
def client() -> TestClient:
    # Do not enter the context: this routing test must not start connector watchers.
    return TestClient(app, raise_server_exceptions=False)


def test_production_auth_route_is_exposed(client: TestClient) -> None:
    response = client.get("/api/v2/auth/me")
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "invalid_token"


def test_valid_clerk_token_returns_verified_identity_and_tenant(client: TestClient) -> None:
    response = client.get(
        "/api/v2/auth/me",
        headers={"Authorization": f"Bearer {_token()}"},
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["auth_provider"] == "clerk"
    assert body["user_id"] == "user_vigil_1"
    assert body["session_id"] == "sess_vigil_1"
    assert body["tenant"] == {"id": "org_vigil_alpha", "slug": "alpha", "role": "admin"}
    assert "token" not in body
    assert "secret" not in body


def test_expired_clerk_token_is_rejected(client: TestClient) -> None:
    now = datetime.now(UTC)
    response = client.get(
        "/api/v2/auth/me",
        headers={
            "Authorization": f"Bearer {_token(iat=int((now - timedelta(minutes=10)).timestamp()), exp=int((now - timedelta(minutes=5)).timestamp()))}"
        },
    )
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "token_expired"


def test_untrusted_authorized_party_is_rejected(client: TestClient) -> None:
    response = client.get(
        "/api/v2/auth/me",
        headers={"Authorization": f"Bearer {_token(azp='https://attacker.example')}"},
    )
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "invalid_token"


def test_tenant_route_rejects_cross_tenant_claim(client: TestClient) -> None:
    response = client.get(
        "/api/v2/tenants/org_vigil_beta/session",
        headers={"Authorization": f"Bearer {_token()}"},
    )
    assert response.status_code == 403
    assert response.json()["error"]["code"] == "tenant_forbidden"


def test_tenant_route_requires_verified_org_membership(client: TestClient) -> None:
    response = client.get(
        "/api/v2/tenants/org_vigil_alpha/session",
        headers={
            "Authorization": f"Bearer {_token(org_id=None, org_role=None, org_slug=None)}"
        },
    )
    assert response.status_code == 403
    assert response.json()["error"]["code"] == "tenant_required"


def test_matching_tenant_route_binds_verified_context(client: TestClient) -> None:
    response = client.get(
        "/api/v2/tenants/org_vigil_alpha/session",
        headers={"Authorization": f"Bearer {_token()}"},
    )
    assert response.status_code == 200, response.text
    assert response.json() == {
        "tenant_id": "org_vigil_alpha",
        "user_id": "user_vigil_1",
        "role": "admin",
        "session_id": "sess_vigil_1",
    }


def test_member_cannot_use_owner_or_admin_authorization(client: TestClient) -> None:
    response = client.get(
        "/api/v2/tenants/org_vigil_alpha/admin-session",
        headers={"Authorization": f"Bearer {_token(org_role='org:member')}"},
    )
    assert response.status_code == 403
    assert response.json()["error"]["code"] == "permission_denied"


def test_admin_can_use_admin_authorization(client: TestClient) -> None:
    response = client.get(
        "/api/v2/tenants/org_vigil_alpha/admin-session",
        headers={"Authorization": f"Bearer {_token()}"},
    )
    assert response.status_code == 200, response.text
    assert response.json()["role"] == "admin"
    assert response.json()["authorization"] == "tenant_admin"
