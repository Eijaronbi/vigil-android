from __future__ import annotations

import asyncio
import uuid

from fastapi.testclient import TestClient
from starlette.requests import Request

from backend.core.errors import rate_limited, validation_failed
from backend.main import app, handle_app_error

client = TestClient(app)


def _request_with_id(request_id: str = "req-test") -> Request:
    scope = {"type": "http", "method": "GET", "path": "/", "headers": []}
    request = Request(scope)
    request.state.request_id = request_id
    return request


def test_healthz_is_alive_without_dependencies() -> None:
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_request_id_is_generated_and_echoed() -> None:
    response = client.get("/healthz")
    request_id = response.headers.get("X-Request-ID")
    assert request_id
    assert str(uuid.UUID(request_id)) == request_id

    echoed = client.get("/healthz", headers={"X-Request-ID": "client-supplied-id"})
    assert echoed.headers["X-Request-ID"] == "client-supplied-id"


def test_readyz_reports_components() -> None:
    response = client.get("/readyz")
    body = response.json()
    assert "components" in body
    assert body["components"]["database"] in {"ok", "unavailable"}
    if body["components"]["database"] == "ok":
        assert response.status_code == 200


def test_app_error_handler_shape() -> None:
    response = asyncio.run(handle_app_error(_request_with_id("rid-1"), validation_failed("bad")))
    assert response.status_code == 400
    payload = __import__("json").loads(response.body)
    assert payload["error"] == {
        "code": "validation_failed",
        "message": "bad",
        "request_id": "rid-1",
    }


def test_app_error_handler_keeps_retry_after() -> None:
    response = asyncio.run(handle_app_error(_request_with_id(), rate_limited(30)))
    assert response.status_code == 429
    assert response.headers["Retry-After"] == "30"
