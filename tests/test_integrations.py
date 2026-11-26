import asyncio
import json
from datetime import datetime, timedelta, timezone

import httpx
import jwt
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.config import settings
from backend.database import get_db
from backend.integrations import executor, runtime
from backend.integrations.credentials import CredentialCipher, params_hash, redact
from backend.integrations.http import TargetBlocked, validate_url
from backend.integrations.providers import OpenAIProvider
from backend.main import app
from backend.models import Base, User
from backend.routers import chat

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


def auth_headers(user: User) -> dict:
    now = datetime.now(timezone.utc)
    payload = {"sub": str(user.id), "iat": now, "exp": now + timedelta(hours=1)}
    token = jwt.encode(payload, settings.jwt_secret_key, algorithm=settings.jwt_algorithm)
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture(autouse=True)
def setup_db():
    Base.metadata.create_all(bind=engine)
    executor._calls.clear()
    yield
    Base.metadata.drop_all(bind=engine)
    executor._calls.clear()
    runtime.reset_transport()


@pytest.fixture
def db():
    session = TestSessionLocal()
    try:
        yield session
    finally:
        session.close()


@pytest.fixture
def user(db):
    row = User(name="Integration User", email="integrations@example.com")
    db.add(row)
    db.commit()
    db.refresh(row)
    return row


def use_transport(handler, *, resolve_dns: bool = False):
    runtime.set_transport(httpx.MockTransport(handler), resolve_dns=resolve_dns)


def json_response(payload, status: int = 200, headers: dict | None = None) -> httpx.Response:
    return httpx.Response(status, json=payload, headers=headers)


class TestRegistry:
    def test_expected_connectors_registered(self):
        import backend.integrations.catalog  # noqa: F401
        from backend.integrations.registry import registry

        ids = {connector.id for connector in registry.all()}
        assert {"n8n", "openclaw", "github", "openai", "generic_http"} <= ids

    def test_every_operation_has_unique_tool_name(self):
        import backend.integrations.catalog  # noqa: F401
        from backend.integrations.registry import registry, tool_name

        names = [
            tool_name(connector.id, operation.id)
            for connector in registry.all()
            for operation in connector.operations.values()
        ]
        assert len(names) == len(set(names))

    def test_tool_specs_only_for_connected(self):
        import backend.integrations.catalog  # noqa: F401
        from backend.integrations.registry import registry

        assert registry.tool_specs(set()) == []
        specs = registry.tool_specs({"github"})
        assert specs and all(spec["function"]["name"].startswith("github__") for spec in specs)


class TestCredentials:
    def test_roundtrip_and_redaction(self):
        cipher = CredentialCipher("test-material")
        blob = cipher.encrypt({"api_key": "secret-value-1234"})
        assert "secret-value" not in blob
        assert cipher.decrypt(blob) == {"api_key": "secret-value-1234"}
        assert redact("secret-value-1234") == "********1234"

    def test_params_hash_is_order_independent(self):
        one = params_hash("n8n", "workflows.list", {"limit": 5, "active": True})
        two = params_hash("n8n", "workflows.list", {"active": True, "limit": 5})
        assert one == two
        assert one != params_hash("n8n", "workflows.list", {"limit": 6})


class TestSSRF:
    def test_blocks_loopback_and_metadata(self):
        for url in (
            "http://127.0.0.1:5678",
            "http://localhost:5678",
            "http://169.254.169.254/latest/meta-data",
            "file:///etc/passwd",
        ):
            with pytest.raises(TargetBlocked):
                validate_url(url)

    def test_allows_private_only_when_explicit(self):
        url = "http://127.0.0.1:5678"
        assert validate_url(url, allow_private=True) == url

    def test_host_allowlist(self):
        with pytest.raises(TargetBlocked):
            validate_url("https://evil.example.com", allowed_hosts=("api.example.com",))
        assert validate_url("https://api.example.com/x", allowed_hosts=("api.example.com",), resolve=False)


class TestConnectorAPI:
    def test_catalog_requires_auth(self):
        response = client.get("/api/integrations")
        assert response.status_code == 401

    def test_connect_n8n_redacts_secrets_and_lists_workflows(self, user):
        calls = []

        def handler(request: httpx.Request) -> httpx.Response:
            calls.append((request.method, request.url.path, request.headers.get("x-n8n-api-key")))
            if request.url.path == "/api/v1/workflows":
                return json_response(
                    {
                        "data": [
                            {
                                "id": "wf1",
                                "name": "Customer Notifications",
                                "active": True,
                                "updatedAt": "2026-10-01T00:00:00Z",
                            }
                        ]
                    }
                )
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        response = client.post(
            "/api/integrations/n8n/connect",
            headers=headers,
            json={
                "config": {"base_url": "https://n8n.test"},
                "secrets": {"api_key": "n8n-secret-1234"},
            },
        )
        assert response.status_code == 200, response.text
        body = response.json()
        assert body["connected"] is True
        assert body["secret_hint"] == "********1234"
        assert "n8n-secret-1234" not in json.dumps(body)

        listed = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={"operation": "workflows.list", "params": {"limit": 5}},
        )
        assert listed.status_code == 200, listed.text
        assert listed.json()["data"][0]["name"] == "Customer Notifications"
        assert calls[0][2] == "n8n-secret-1234"

    def test_write_requires_approval_and_replay_is_rejected(self, user):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path == "/api/v1/workflows":
                return json_response({"data": []})
            if request.url.path == "/api/v1/workflows/wf1/activate":
                return json_response({"id": "wf1", "active": True})
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        client.post(
            "/api/integrations/n8n/connect",
            headers=headers,
            json={"config": {"base_url": "https://n8n.test"}, "secrets": {"api_key": "key"}},
        )
        pending = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={"operation": "workflows.activate", "params": {"workflow_id": "wf1"}},
        )
        assert pending.status_code == 202
        token = pending.json()["approval_token"]

        done = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={
                "operation": "workflows.activate",
                "params": {"workflow_id": "wf1"},
                "approval_token": token,
            },
        )
        assert done.status_code == 200, done.text
        assert done.json()["data"]["verified"] is True

        replay = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={
                "operation": "workflows.activate",
                "params": {"workflow_id": "wf1"},
                "approval_token": token,
            },
        )
        assert replay.status_code == 409
        assert replay.json()["error"]["code"] == "approval_reused"

    def test_approval_is_bound_to_params(self, user):
        use_transport(lambda request: json_response({"data": []}))
        headers = auth_headers(user)
        client.post(
            "/api/integrations/n8n/connect",
            headers=headers,
            json={"config": {"base_url": "https://n8n.test"}, "secrets": {"api_key": "key"}},
        )
        token = client.post(
            "/api/integrations/n8n/approvals",
            headers=headers,
            json={"operation": "workflows.deactivate", "params": {"workflow_id": "wf1"}},
        ).json()["approval_token"]
        response = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={
                "operation": "workflows.deactivate",
                "params": {"workflow_id": "wf2"},
                "approval_token": token,
            },
        )
        assert response.status_code == 409
        assert response.json()["error"]["code"] == "approval_mismatch"

    def test_disconnect_removes_connection(self, user):
        use_transport(lambda request: json_response({"login": "octocat"})
                      if request.url.path == "/user"
                      else json_response({}, status=404))
        headers = auth_headers(user)
        client.post(
            "/api/integrations/github/connect",
            headers=headers,
            json={"config": {}, "secrets": {"token": "ghp_secret"}},
        )
        removed = client.post(
            "/api/integrations/github/disconnect", headers=headers, json={}
        )
        assert removed.status_code == 200
        assert removed.json()["removed"] is True
        catalog = client.get("/api/integrations", headers=headers).json()
        github = next(item for item in catalog["connectors"] if item["id"] == "github")
        assert github["connected"] is False


class TestGitHubConnector:
    def test_reads_issues_and_pull_requests(self, user):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path == "/user":
                return json_response({"login": "octocat"})
            if request.url.path == "/repos/acme/app/issues":
                return json_response(
                    [
                        {
                            "number": 7,
                            "title": "Crash on launch",
                            "state": "open",
                            "user": {"login": "alice"},
                            "labels": [{"name": "bug"}],
                        },
                        {
                            "number": 8,
                            "title": "A pull request",
                            "pull_request": {"url": "https://api.github.test/pr/8"},
                        },
                    ]
                )
            if request.url.path == "/repos/acme/app/pulls":
                return json_response(
                    [{"number": 3, "title": "Add tests", "state": "open", "head": {"ref": "feat"}, "base": {"ref": "main"}}]
                )
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        client.post(
            "/api/integrations/github/connect",
            headers=headers,
            json={"config": {"default_repo": "acme/app"}, "secrets": {"token": "ghp_secret"}},
        )
        issues = client.post(
            "/api/integrations/github/execute",
            headers=headers,
            json={"operation": "issues.list", "params": {}},
        )
        assert issues.status_code == 200
        assert [item["number"] for item in issues.json()["data"]] == [7]
        pulls = client.post(
            "/api/integrations/github/execute",
            headers=headers,
            json={"operation": "pulls.list", "params": {}},
        )
        assert pulls.status_code == 200
        assert pulls.json()["data"][0]["title"] == "Add tests"

    def test_create_issue_needs_approval(self, user):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path == "/user":
                return json_response({"login": "octocat"})
            if request.url.path == "/repos/acme/app/issues" and request.method == "POST":
                return json_response({"number": 9, "title": "New bug", "state": "open"}, status=201)
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        client.post(
            "/api/integrations/github/connect",
            headers=headers,
            json={"config": {"default_repo": "acme/app"}, "secrets": {"token": "ghp_secret"}},
        )
        pending = client.post(
            "/api/integrations/github/execute",
            headers=headers,
            json={"operation": "issues.create", "params": {"title": "New bug"}},
        )
        assert pending.status_code == 202
        token = pending.json()["approval_token"]
        created = client.post(
            "/api/integrations/github/execute",
            headers=headers,
            json={
                "operation": "issues.create",
                "params": {"title": "New bug"},
                "approval_token": token,
            },
        )
        assert created.status_code == 200, created.text
        assert created.json()["data"]["issue"]["number"] == 9


class TestOpenClawAndGeneric:
    def test_openclaw_uses_bearer_auth_and_custom_prefix(self, user):
        seen = {}

        def handler(request: httpx.Request) -> httpx.Response:
            seen["auth"] = request.headers.get("authorization")
            if request.url.path == "/v2/workflows":
                return json_response({"data": [{"id": "a1", "name": "Agent", "active": False}]})
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        connected = client.post(
            "/api/integrations/openclaw/connect",
            headers=headers,
            json={
                "config": {
                    "base_url": "https://claw.test",
                    "api_prefix": "/v2",
                    "auth_style": "bearer",
                },
                "secrets": {"api_key": "claw-key"},
            },
        )
        assert connected.status_code == 200, connected.text
        listed = client.post(
            "/api/integrations/openclaw/execute",
            headers=headers,
            json={"operation": "workflows.list", "params": {}},
        )
        assert listed.status_code == 200
        assert listed.json()["data"][0]["name"] == "Agent"
        assert seen["auth"] == "Bearer claw-key"

    def test_generic_endpoint_allowlist(self, user):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path == "/v1/status":
                return json_response({"ok": True})
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        headers = auth_headers(user)
        endpoints = json.dumps(
            [{"id": "status", "method": "GET", "path": "/v1/status", "params": ["verbose"]}]
        )
        connected = client.post(
            "/api/integrations/generic_http/connect",
            headers=headers,
            json={
                "config": {
                    "base_url": "https://api.test",
                    "auth_type": "bearer",
                    "endpoints": endpoints,
                },
                "secrets": {"token": "api-token"},
            },
        )
        assert connected.status_code == 200, connected.text

        pending = client.post(
            "/api/integrations/generic_http/execute",
            headers=headers,
            json={"operation": "request", "params": {"endpoint_id": "status", "params": {"verbose": "1"}}},
        )
        assert pending.status_code == 202
        token = pending.json()["approval_token"]
        result = client.post(
            "/api/integrations/generic_http/execute",
            headers=headers,
            json={
                "operation": "request",
                "params": {"endpoint_id": "status", "params": {"verbose": "1"}},
                "approval_token": token,
            },
        )
        assert result.status_code == 200
        assert result.json()["data"]["json"] == {"ok": True}

        bad = client.post(
            "/api/integrations/generic_http/execute",
            headers=headers,
            json={"operation": "request", "params": {"endpoint_id": "missing"}},
        )
        assert bad.status_code == 202
        bad_token = bad.json()["approval_token"]
        rejected = client.post(
            "/api/integrations/generic_http/execute",
            headers=headers,
            json={
                "operation": "request",
                "params": {"endpoint_id": "missing"},
                "approval_token": bad_token,
            },
        )
        assert rejected.status_code == 400
        assert rejected.json()["error"]["code"] == "validation_failed"

    def test_generic_rejects_absolute_endpoint_path(self, user):
        use_transport(lambda request: json_response({}))
        headers = auth_headers(user)
        response = client.post(
            "/api/integrations/generic_http/connect",
            headers=headers,
            json={
                "config": {
                    "base_url": "https://api.test",
                    "auth_type": "none",
                    "endpoints": [{"id": "x", "method": "GET", "path": "https://evil.test/x"}],
                },
                "secrets": {},
            },
        )
        assert response.status_code == 409
        assert response.json()["error"]["code"] == "config_error"


class TestChatTools:
    def test_only_connected_tools_are_exposed_and_executed(self, user, db):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path == "/api/v1/workflows":
                return json_response({"data": [{"id": "wf1", "name": "Digest", "active": True}]})
            return json_response({"message": "not found"}, status=404)

        use_transport(handler)
        assert chat._integration_tools(db, user.id) == []
        client.post(
            "/api/integrations/n8n/connect",
            headers=auth_headers(user),
            json={"config": {"base_url": "https://n8n.test"}, "secrets": {"api_key": "key"}},
        )
        specs = chat._integration_tools(db, user.id)
        assert any(spec["function"]["name"] == "n8n__workflows_list" for spec in specs)
        assert not any(spec["function"]["name"].startswith("github__") for spec in specs)

        result = asyncio.run(
            chat._execute_tool("n8n__workflows_list", {"limit": 3}, db, user.id)
        )
        assert "Digest" in result

    def test_write_tool_tells_model_to_request_approval(self, user, db):
        use_transport(lambda request: json_response({"data": []}))
        connect = client.post(
            "/api/integrations/n8n/connect",
            headers=auth_headers(user),
            json={"config": {"base_url": "https://n8n.test"}, "secrets": {"api_key": "key"}},
        )
        assert connect.status_code == 200, connect.text
        result = asyncio.run(
            chat._execute_tool(
                "n8n__workflows_activate", {"workflow_id": "wf1"}, db, user.id
            )
        )
        assert "approval" in result.lower()


class TestProvider:
    def test_complete_and_error_mapping(self):
        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path.endswith("/chat/completions"):
                return json_response(
                    {"model": "gpt-test", "choices": [{"message": {"content": "hi"}}], "usage": {"total_tokens": 3}}
                )
            return json_response({"error": {"message": "bad key"}}, status=401)

        provider = OpenAIProvider(
            api_key="sk-test",
            base_url="https://api.openai.test/v1",
            model="gpt-test",
            transport=httpx.MockTransport(handler),
        )
        result = asyncio.run(provider.complete([{"role": "user", "content": "hello"}]))
        assert result["choices"][0]["message"]["content"] == "hi"

        bad = OpenAIProvider(
            api_key="sk-bad",
            base_url="https://api.openai.test/v1",
            transport=httpx.MockTransport(lambda request: json_response({"error": "bad"}, status=401)),
        )
        with pytest.raises(Exception) as error:
            asyncio.run(bad.complete([{"role": "user", "content": "hello"}]))
        assert getattr(error.value, "code", "") == "auth_failed"

    def test_stream_parses_sse(self):
        payload = (
            'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
            'data: {"choices":[{"delta":{"content":"lo"}}]}\n\n'
            "data: [DONE]\n\n"
        )

        def handler(request: httpx.Request) -> httpx.Response:
            return httpx.Response(200, content=payload, headers={"content-type": "text/event-stream"})

        provider = OpenAIProvider(
            api_key="sk-test",
            base_url="https://api.openai.test/v1",
            transport=httpx.MockTransport(handler),
        )

        async def collect():
            chunks = []
            async for chunk in provider.stream([{"role": "user", "content": "hi"}]):
                chunks.append(chunk)
            return chunks

        assert asyncio.run(collect()) == ["Hel", "lo"]


class TestAudit:
    def test_execution_is_audited_without_secrets(self, user):
        use_transport(lambda request: json_response({"data": []}))
        headers = auth_headers(user)
        connect = client.post(
            "/api/integrations/n8n/connect",
            headers=headers,
            json={"config": {"base_url": "https://n8n.test"}, "secrets": {"api_key": "super-secret"}},
        )
        assert connect.status_code == 200, connect.text
        run = client.post(
            "/api/integrations/n8n/execute",
            headers=headers,
            json={"operation": "workflows.list", "params": {}},
        )
        assert run.status_code == 200
        audit = client.get("/api/integrations/n8n/audit", headers=headers)
        assert audit.status_code == 200
        rows = audit.json()["audit"]
        assert rows and rows[0]["operation"] == "workflows.list"
        assert "super-secret" not in json.dumps(rows)


def test_connection_is_encrypted_at_rest(user, db):
    use_transport(lambda request: json_response({"login": "octocat"}) if request.url.path == "/user" else json_response({}))
    client.post(
        "/api/integrations/github/connect",
        headers=auth_headers(user),
        json={"config": {}, "secrets": {"token": "ghp_plaintext"}},
    )
    row = executor.get_connection(db, user.id, "github")
    assert row is not None
    assert "ghp_plaintext" not in (row.secret_blob or "")
    assert executor.cipher().decrypt(row.secret_blob)["token"] == "ghp_plaintext"


def test_rate_limit_returns_429(monkeypatch):
    monkeypatch.setattr(executor, "RATE_LIMIT", 1)
    executor._calls.clear()
    executor._check_rate_limit(999, "n8n")
    with pytest.raises(Exception) as error:
        executor._check_rate_limit(999, "n8n")
    assert getattr(error.value, "code", "") == "rate_limited"
    assert getattr(error.value, "status_code", 0) == 429
