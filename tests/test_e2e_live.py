"""End-to-end API tests against a running Vigil backend.

Run against the VM backend:

    cd <repo>
    VIGIL_E2E_BASE_URL=http://127.0.0.1:8010 .venv/bin/python -m pytest tests/test_e2e_live.py -v

The suite is skipped unless VIGIL_E2E_BASE_URL is set, so it never breaks a
normal unit-test run.
"""

from __future__ import annotations

import os
import time
import uuid

import httpx
import pytest

BASE_URL = os.environ.get("VIGIL_E2E_BASE_URL", "").rstrip("/")
DEMO_EMAIL = os.environ.get("VIGIL_E2E_EMAIL", "demo@vigilapp.io")
DEMO_PASSWORD = os.environ.get("VIGIL_E2E_PASSWORD", "VigilDemo!2026")

pytestmark = pytest.mark.skipif(
    not BASE_URL, reason="set VIGIL_E2E_BASE_URL to run the live API suite"
)


@pytest.fixture(scope="session")
def client() -> httpx.Client:
    with httpx.Client(base_url=BASE_URL, timeout=20.0) as c:
        yield c


@pytest.fixture(scope="session")
def token(client: httpx.Client) -> str:
    response = client.post(
        "/api/auth/login",
        json={"email": DEMO_EMAIL, "password": DEMO_PASSWORD},
    )
    assert response.status_code == 200, response.text
    return response.json()["token"]


@pytest.fixture(scope="session")
def auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_health_and_readiness(client: httpx.Client) -> None:
    health = client.get("/api/health")
    assert health.status_code == 200
    assert health.json()["status"] == "healthy"

    ready = client.get("/readyz")
    assert ready.status_code == 200
    components = ready.json()["components"]
    assert components["database"] == "ok"
    assert components["redis"] == "ok"


def test_metrics_exposition(client: httpx.Client) -> None:
    response = client.get("/metrics")
    assert response.status_code == 200
    body = response.text
    assert "vigil_http_requests_total" in body
    assert "vigil_build_info" in body


def test_authentication_required(client: httpx.Client) -> None:
    assert client.get("/api/messages").status_code in (401, 403)
    assert client.get("/api/targets").status_code in (401, 403)
    assert client.get("/api/alerts").status_code in (401, 403)
    assert client.get("/api/integrations").status_code in (401, 403)


def test_invalid_token_rejected(client: httpx.Client) -> None:
    response = client.get(
        "/api/messages", headers={"Authorization": "Bearer not-a-real-token"}
    )
    assert response.status_code in (401, 403)


def test_registration_login_and_me(client: httpx.Client) -> None:
    email = f"e2e-{uuid.uuid4().hex[:10]}@vigilapp.io"
    registered = client.post(
        "/api/auth/register",
        json={"name": "E2E", "email": email, "password": "VigilE2E!2026"},
    )
    assert registered.status_code == 200, registered.text
    assert registered.json()["token"]

    logged_in = client.post(
        "/api/auth/login",
        json={"email": email, "password": "VigilE2E!2026"},
    )
    assert logged_in.status_code == 200
    user_token = logged_in.json()["token"]

    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {user_token}"})
    assert me.status_code == 200
    assert me.json()["email"] == email


def test_bad_password_rejected(client: httpx.Client) -> None:
    response = client.post(
        "/api/auth/login",
        json={"email": DEMO_EMAIL, "password": "definitely-wrong"},
    )
    assert response.status_code in (400, 401, 403)


def test_seeded_reads(client: httpx.Client, auth: dict[str, str]) -> None:
    messages = client.get("/api/messages", params={"limit": 50}, headers=auth)
    assert messages.status_code == 200
    assert isinstance(messages.json(), list)
    assert messages.json(), "seeded messages should be present"

    alerts = client.get("/api/alerts", headers=auth)
    assert alerts.status_code == 200
    assert isinstance(alerts.json().get("alerts"), list)

    targets = client.get("/api/targets", headers=auth)
    assert targets.status_code == 200
    assert isinstance(targets.json().get("targets"), list)

    connectors = client.get("/api/integrations", headers=auth)
    assert connectors.status_code == 200
    assert isinstance(connectors.json().get("connectors"), list)

    stats = client.get("/api/dashboard/stats", headers=auth)
    assert stats.status_code == 200
    assert isinstance(stats.json().get("total_messages"), int)


def test_message_round_trip(client: httpx.Client, auth: dict[str, str]) -> None:
    marker = f"e2e-marker-{uuid.uuid4().hex[:8]}"
    created = client.post(
        "/api/messages",
        headers=auth,
        json={
            "source": "telegram",
            "group_name": "Team Standup",
            "sender": "vigil-app",
            "text": marker,
        },
    )
    assert created.status_code in (200, 201), created.text

    listed = client.get("/api/messages", params={"limit": 100}, headers=auth)
    assert marker in listed.text


def test_group_lifecycle(client: httpx.Client, auth: dict[str, str]) -> None:
    created = client.post(
        "/api/groups",
        headers=auth,
        json={
            "name": f"E2E Group {uuid.uuid4().hex[:6]}",
            "source": "telegram",
            "external_id": f"e2e-{uuid.uuid4().hex[:8]}",
        },
    )
    assert created.status_code in (200, 201), created.text
    group_id = created.json()["id"]

    listed = client.get("/api/groups", headers=auth)
    assert listed.status_code == 200
    assert any(g["id"] == group_id for g in listed.json())

    deleted = client.delete(f"/api/groups/{group_id}", headers=auth)
    assert deleted.status_code in (200, 204)


def test_expected_messages_lifecycle(client: httpx.Client, auth: dict[str, str]) -> None:
    created = client.post(
        "/api/expected",
        headers=auth,
        json={
            "platform": "whatsapp",
            "contact": "+2348000000000",
            "keywords": "e2e",
            "note": "e2e expectation",
        },
    )
    assert created.status_code in (200, 201), created.text
    expected_id = created.json()["id"]

    listed = client.get("/api/expected", headers=auth)
    assert listed.status_code == 200
    assert any(e["id"] == expected_id for e in listed.json()["expected"])

    deleted = client.delete(f"/api/expected/{expected_id}", headers=auth)
    assert deleted.status_code in (200, 204)


def test_security_headers(client: httpx.Client) -> None:
    response = client.get("/api/health")
    assert response.headers["x-content-type-options"] == "nosniff"
    assert response.headers["x-frame-options"] == "DENY"
    assert "referrer-policy" in response.headers
    assert "permissions-policy" in response.headers


def test_cors_only_for_allowed_origins(client: httpx.Client) -> None:
    response = client.get("/api/health", headers={"Origin": "https://evil.example"})
    assert "access-control-allow-origin" not in response.headers


def test_oversized_body_rejected(client: httpx.Client, auth: dict[str, str]) -> None:
    response = client.post(
        "/api/messages",
        headers=auth,
        json={
            "source": "telegram",
            "group_name": "Team Standup",
            "sender": "vigil-app",
            "text": "x" * (12 * 1024 * 1024),
        },
    )
    assert response.status_code in (413, 422)


def test_rate_limiter_engages(client: httpx.Client, auth: dict[str, str]) -> None:
    limited = 0
    for _ in range(200):
        response = client.get("/api/messages", params={"limit": 1}, headers=auth)
        if response.status_code == 429:
            limited += 1
            break
    assert limited == 1, "rate limiter did not reject a burst"


def test_unknown_route_returns_404(client: httpx.Client) -> None:
    assert client.get("/api/does-not-exist").status_code == 404
