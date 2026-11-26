from backend.core.errors import AppError
from backend.integrations.http import join_url


def base_url(ctx, key: str = "base_url") -> str:
    value = str(ctx.config.get(key) or "").strip()
    if not value:
        raise AppError("config_error", f"Set {key} before using this connector.", 409)
    return value.rstrip("/")


def allow_private(ctx) -> bool:
    return bool(ctx.config.get("allow_private_network"))


def allowed_hosts(ctx) -> tuple[str, ...]:
    raw = ctx.config.get("allowed_hosts") or ""
    if isinstance(raw, str):
        entries = [part.strip() for part in raw.split(",")]
    elif isinstance(raw, list):
        entries = [str(part).strip() for part in raw]
    else:
        entries = []
    return tuple(entry for entry in entries if entry)


async def request(ctx, method: str, path: str, *, headers=None, params=None, body=None):
    return await ctx.http.request(
        method,
        join_url(base_url(ctx), path),
        headers=headers,
        params=params,
        json_body=body,
        allow_private=allow_private(ctx),
        allowed_hosts=allowed_hosts(ctx),
    )
