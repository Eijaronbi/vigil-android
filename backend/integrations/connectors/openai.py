from backend.core.errors import AppError
from backend.integrations.connectors._common import allow_private
from backend.integrations.http import join_url
from backend.integrations.registry import Connector, Operation, registry


def _base(ctx) -> str:
    return str(ctx.config.get("base_url") or "https://api.openai.com/v1").rstrip("/")


def _headers(ctx) -> dict:
    key = ctx.secrets.get("api_key", "")
    if not key:
        raise AppError("auth_failed", "No OpenAI API key is configured.", 401)
    return {
        "Authorization": f"Bearer {key}",
        "Content-Type": "application/json",
        "Accept": "application/json",
    }


async def _request(ctx, method: str, path: str, *, body=None):
    return await ctx.http.request(
        method,
        join_url(_base(ctx), path),
        headers=_headers(ctx),
        json_body=body,
        allow_private=allow_private(ctx),
        allowed_hosts=("api.openai.com",) if not ctx.config.get("base_url") else (),
    )


async def health(ctx, _params=None):
    resp = await _request(ctx, "GET", "/models")
    body = resp.json if isinstance(resp.json, dict) else {}
    models = body.get("data", [])
    return {"status": "ok", "detail": f"OpenAI reachable ({len(models)} models visible)."}


async def list_models(ctx, _params):
    resp = await _request(ctx, "GET", "/models")
    body = resp.json if isinstance(resp.json, dict) else {}
    return [
        {"id": item.get("id"), "owned_by": item.get("owned_by")}
        for item in body.get("data", [])
    ]


async def complete(ctx, params):
    messages = params["messages"]
    if not isinstance(messages, list) or not messages:
        raise AppError("validation_failed", "messages must be a non-empty list.", 400)
    body = {
        "model": params.get("model") or ctx.config.get("model") or "gpt-4o-mini",
        "messages": messages,
    }
    if params.get("temperature") is not None:
        body["temperature"] = params["temperature"]
    if params.get("max_tokens") is not None:
        body["max_tokens"] = params["max_tokens"]
    if params.get("response_format"):
        body["response_format"] = {"type": params["response_format"]}
    resp = await _request(ctx, "POST", "/chat/completions", body=body)
    payload = resp.json if isinstance(resp.json, dict) else {}
    choice = (payload.get("choices") or [{}])[0]
    message = choice.get("message") or {}
    return {
        "content": message.get("content"),
        "model": payload.get("model"),
        "usage": payload.get("usage"),
    }


registry.register(
    Connector(
        id="openai",
        name="OpenAI",
        description="Use OpenAI as a service connector. The assistant's model provider is configured separately.",
        category="ai",
        docs_url="https://platform.openai.com/docs/api-reference",
        auth_fields={"api_key": "Required project API key. A ChatGPT subscription does not include API access."},
        config_fields={
            "base_url": "Optional OpenAI-compatible base (default https://api.openai.com/v1).",
            "model": "Default model for chat.complete.",
        },
        health=health,
        operations={
            "models.list": Operation(
                id="models.list",
                summary="List models visible to this API key.",
                handler=list_models,
            ),
            "chat.complete": Operation(
                id="chat.complete",
                summary="Run one chat completion through the connected OpenAI account.",
                handler=complete,
                params={
                    "messages": "Chat messages list.",
                    "model": "Optional model override.",
                    "temperature": "Optional sampling temperature.",
                    "max_tokens": "Optional token limit.",
                    "response_format": "Optional response format: json_object.",
                },
                required=("messages",),
                param_types={"messages": "array", "temperature": "number", "max_tokens": "integer"},
                write=True,
                requires_approval=True,
            ),
        },
    )
)
