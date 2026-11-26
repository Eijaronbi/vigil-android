import json
from urllib.parse import urlparse

from backend.core.errors import AppError
from backend.integrations.connectors._common import allow_private, allowed_hosts
from backend.integrations.http import join_url, validate_url
from backend.integrations.registry import Connector, Operation, registry


def _base(ctx) -> str:
    value = str(ctx.config.get("base_url") or "").strip()
    if not value:
        raise AppError("config_error", "Set base_url before using this connector.", 409)
    return value.rstrip("/")


def _endpoints(ctx) -> list[dict]:
    raw = ctx.config.get("endpoints")
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError as exc:
            raise AppError("config_error", "endpoints must be valid JSON.", 409) from exc
    if not isinstance(raw, list):
        raise AppError("config_error", "endpoints must be a list.", 409)
    endpoints = []
    for item in raw:
        if not isinstance(item, dict) or not item.get("id") or not item.get("path"):
            continue
        path = str(item["path"])
        if "://" in path:
            raise AppError("config_error", "Endpoint paths must be relative.", 409)
        endpoints.append(
            {
                "id": str(item["id"]),
                "method": str(item.get("method", "GET")).upper(),
                "path": path if path.startswith("/") else f"/{path}",
                "description": str(item.get("description", ""))[:200],
                "params": {str(name) for name in item.get("params", [])},
                "write": bool(item.get("write", False)),
            }
        )
    if len(endpoints) > 50:
        raise AppError("config_error", "At most 50 endpoints are allowed.", 409)
    return endpoints


def _auth_headers(ctx) -> dict:
    kind = str(ctx.config.get("auth_type") or "bearer").lower()
    headers = {"Accept": "application/json"}
    if kind == "none":
        return headers
    if kind == "bearer":
        token = ctx.secrets.get("token", "")
        if not token:
            raise AppError("auth_failed", "No bearer token is configured.", 401)
        headers["Authorization"] = f"Bearer {token}"
        return headers
    if kind == "api_key":
        key = ctx.secrets.get("api_key", "")
        header = str(ctx.config.get("auth_header") or "X-API-Key")
        if not key:
            raise AppError("auth_failed", "No API key is configured.", 401)
        headers[header] = key
        return headers
    if kind == "basic":
        import base64

        username = str(ctx.secrets.get("username", ""))
        password = str(ctx.secrets.get("password", ""))
        if not username:
            raise AppError("auth_failed", "No basic-auth username is configured.", 401)
        raw = f"{username}:{password}".encode()
        headers["Authorization"] = "Basic " + base64.b64encode(raw).decode()
        return headers
    raise AppError("config_error", "Unsupported auth_type.", 409)


async def health(ctx, _params=None):
    base = _base(ctx)
    validate_url(
        base,
        allow_private=allow_private(ctx),
        allowed_hosts=allowed_hosts(ctx),
        resolve=False,
    )
    endpoints = _endpoints(ctx)
    return {
        "status": "ok",
        "detail": f"Configured for {urlparse(base).hostname} with {len(endpoints)} endpoints.",
    }


async def request_endpoint(ctx, params):
    endpoints = {item["id"]: item for item in _endpoints(ctx)}
    endpoint = endpoints.get(str(params.get("endpoint_id", "")))
    if endpoint is None:
        raise AppError("validation_failed", "Unknown endpoint_id for this connection.", 400)
    supplied = params.get("params") or {}
    if not isinstance(supplied, dict):
        raise AppError("validation_failed", "params must be an object.", 400)
    unknown = sorted(set(supplied) - endpoint["params"])
    if unknown:
        raise AppError("validation_failed", f"Unsupported endpoint parameter: {', '.join(unknown)}.", 400)
    method = endpoint["method"]
    if method not in ("GET", "POST", "PUT", "PATCH", "DELETE"):
        raise AppError("config_error", "Unsupported endpoint method.", 409)
    url = join_url(_base(ctx), endpoint["path"])
    kwargs = {
        "headers": _auth_headers(ctx),
        "allow_private": allow_private(ctx),
        "allowed_hosts": allowed_hosts(ctx),
    }
    if method == "GET":
        kwargs["params"] = supplied
    else:
        kwargs["json_body"] = supplied
    result = await ctx.http.request(method, url, **kwargs)
    return {
        "status": result.status,
        "json": result.json,
        "text": None if result.json is not None else result.text[:4000],
    }


registry.register(
    Connector(
        id="generic_http",
        name="Custom API",
        description="Call explicitly allowlisted HTTP endpoints on one configured service.",
        category="developer",
        auth_fields={
            "token": "Optional bearer token; required when auth_type is bearer.",
            "api_key": "Optional API key; required when auth_type is api_key.",
            "username": "Optional basic-auth username.",
            "password": "Optional basic-auth password.",
        },
        config_fields={
            "base_url": "Service base URL (required).",
            "auth_type": "bearer, api_key, basic or none.",
            "auth_header": "Header name for api_key auth (default X-API-Key).",
            "allowed_hosts": "Optional comma-separated host allowlist.",
            "endpoints": 'JSON list: [{"id":"x","method":"GET","path":"/x","params":["q"],"write":false}]',
            "allow_private_network": "true only for an explicitly scoped private service.",
        },
        health=health,
        operations={
            "request": Operation(
                id="request",
                summary="Call one allowlisted endpoint with declared parameters.",
                handler=request_endpoint,
                params={
                    "endpoint_id": "Endpoint id from the connection manifest.",
                    "params": "Object of parameters declared for that endpoint.",
                },
                required=("endpoint_id",),
                param_types={"params": "object"},
                write=True,
                requires_approval=True,
            )
        },
    )
)
