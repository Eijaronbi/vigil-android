import logging
import time

from fastapi import Request
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.responses import JSONResponse, Response

from backend.config import settings

log = logging.getLogger("vigil.ratelimit")

REQUEST_COUNTS: dict[str, list[float]] = {}
RATE_LIMIT = 60
RATE_WINDOW = 60

AUTH_FAILURES: dict[str, list[float]] = {}
AUTH_FAIL_LIMIT = 5
AUTH_FAIL_WINDOW = 300

_redis_client = None
_redis_checked = False


def _redis():
    """Shared Redis client used for cross-instance rate limiting."""
    global _redis_client, _redis_checked
    if _redis_checked:
        return _redis_client
    _redis_checked = True
    if not settings.redis_url:
        return None
    try:
        import redis

        client = redis.Redis.from_url(
            settings.redis_url,
            socket_connect_timeout=1,
            socket_timeout=1,
            decode_responses=True,
        )
        client.ping()
        _redis_client = client
    except Exception:
        _redis_client = None
        log.warning("redis unavailable for rate limiting; using in-process fallback")
    return _redis_client


def _limit_for(path: str) -> int:
    if path.startswith("/api/chat") or path.startswith("/api/public"):
        return settings.rate_limit_llm
    if path.startswith("/api/messages") and "POST" in path:
        return settings.rate_limit_ingest
    return settings.rate_limit_default


def _scope(path: str) -> str:
    if path.startswith("/api/chat") or path.startswith("/api/public"):
        return "llm"
    if path.startswith("/api/messages"):
        return "ingest"
    return "default"


class SecurityHeadersMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next):
        if request.scope.get("type") == "websocket":
            return await call_next(request)
        response: Response = await call_next(request)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["X-XSS-Protection"] = "0"
        response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
        response.headers["Permissions-Policy"] = "camera=(), microphone=(self), geolocation=()"
        response.headers["Cross-Origin-Opener-Policy"] = "same-origin"
        response.headers["Cross-Origin-Resource-Policy"] = "same-site"
        response.headers["X-Permitted-Cross-Domain-Policies"] = "none"
        if settings.env.lower() == "production":
            response.headers["Strict-Transport-Security"] = (
                "max-age=63072000; includeSubDomains; preload"
            )
        if "text/html" in (response.headers.get("content-type", "")):
            response.headers["Content-Security-Policy"] = (
                "default-src 'self'; "
                "script-src 'self' 'unsafe-inline' https: https://accounts.google.com https://apis.google.com; "
                "style-src 'self' 'unsafe-inline' https:; "
                "img-src 'self' data: blob: https:; "
                "font-src 'self' data: https:; "
                "connect-src 'self' https: wss: https://accounts.google.com https://api.github.com; "
                "media-src 'self' blob: data: https:; "
                "frame-src 'self' https://accounts.google.com https://github.com; "
                "object-src 'none'; "
                "base-uri 'self'"
            )
        return response


class BodySizeLimitMiddleware(BaseHTTPMiddleware):
    """Reject oversized request bodies before they reach a handler."""

    async def dispatch(self, request: Request, call_next):
        raw = request.headers.get("content-length")
        if raw:
            try:
                length = int(raw)
            except ValueError:
                return JSONResponse(
                    status_code=400,
                    content={"error": {"code": "bad_request", "message": "Invalid Content-Length"}},
                )
            limit = settings.max_upload_mb * 1024 * 1024
            if length > limit:
                return JSONResponse(
                    status_code=413,
                    content={
                        "error": {
                            "code": "payload_too_large",
                            "message": f"Request body exceeds {settings.max_upload_mb} MB",
                        }
                    },
                )
        return await call_next(request)


def check_auth_rate_limit(client: str) -> bool:
    now = time.time()
    failures = AUTH_FAILURES.get(client, [])
    failures = [t for t in failures if now - t < AUTH_FAIL_WINDOW]
    AUTH_FAILURES[client] = failures
    return len(failures) < AUTH_FAIL_LIMIT


def record_auth_failure(client: str):
    AUTH_FAILURES.setdefault(client, []).append(time.time())


def reset_auth_rate_limit(client: str):
    AUTH_FAILURES.pop(client, None)


def check_auth_rate_limit_redis(client: str) -> bool:
    """Shared auth-failure limiter used when Redis is available."""
    redis = _redis()
    if redis is None:
        return check_auth_rate_limit(client)
    try:
        key = f"vigil:authfail:{client}"
        count = redis.incr(key)
        if count == 1:
            redis.expire(key, AUTH_FAIL_WINDOW)
        return count < AUTH_FAIL_LIMIT
    except Exception:
        return check_auth_rate_limit(client)


def record_auth_failure_redis(client: str):
    redis = _redis()
    if redis is None:
        record_auth_failure(client)
        return
    try:
        key = f"vigil:authfail:{client}"
        count = redis.incr(key)
        if count == 1:
            redis.expire(key, AUTH_FAIL_WINDOW)
    except Exception:
        record_auth_failure(client)


def reset_auth_rate_limit_redis(client: str):
    redis = _redis()
    if redis is None:
        reset_auth_rate_limit(client)
        return
    try:
        redis.delete(f"vigil:authfail:{client}")
    except Exception:
        reset_auth_rate_limit(client)


class RateLimitMiddleware(BaseHTTPMiddleware):
    """Distributed fixed-window rate limiter (Redis) with in-process fallback.

    The limiter is shared across every API instance so a horizontally scaled
    deployment enforces one global budget per client instead of one per process.
    """

    async def dispatch(self, request: Request, call_next):
        if "/api" not in request.url.path:
            return await call_next(request)
        client = request.client.host if request.client else "unknown"
        forwarded = request.headers.get("x-forwarded-for")
        if forwarded:
            client = forwarded.split(",")[0].strip()
        path = request.url.path
        limit = _limit_for(path)
        window = RATE_WINDOW
        bucket = int(time.time() // window)
        key = f"vigil:rl:{_scope(path)}:{client}:{bucket}"
        redis = _redis()
        if redis is not None:
            try:
                count = redis.incr(key)
                if count == 1:
                    redis.expire(key, window + 1)
                if count > limit:
                    retry = window - int(time.time() % window)
                    return JSONResponse(
                        status_code=429,
                        content={
                            "error": {
                                "code": "rate_limit",
                                "message": "Too many requests",
                                "retry_after": retry,
                            }
                        },
                        headers={"Retry-After": str(retry)},
                    )
                return await call_next(request)
            except Exception:
                log.warning("redis rate limit failed; falling back to in-process limiter")

        now = time.time()
        timestamps = REQUEST_COUNTS.get(client, [])
        timestamps = [t for t in timestamps if now - t < RATE_WINDOW]
        if len(timestamps) >= limit:
            return JSONResponse(
                status_code=429,
                content={"error": {"code": "rate_limit", "message": "Too many requests"}},
                headers={"Retry-After": str(RATE_WINDOW)},
            )
        timestamps.append(now)
        REQUEST_COUNTS[client] = timestamps
        return await call_next(request)
