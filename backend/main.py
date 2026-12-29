import asyncio
import logging
import time
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import Depends, FastAPI, Query, Request, WebSocket
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel
from sqlalchemy import text

from backend.config import production_problems, settings
from backend.core.errors import AppError
from backend.core.ids import uuid7_str
from backend.core.startup import validate_startup
from backend.database import engine, init_db
from backend.middleware import (
    BodySizeLimitMiddleware,
    RateLimitMiddleware,
    SecurityHeadersMiddleware,
)
from backend.observability import (
    begin_request,
    observe,
    record_rate_limit_rejection,
    render as render_metrics,
    route_label,
)
from backend.routers.auth import decode_token, get_current_user
from backend.routers import admin, agents, alerts, auth, call_messages, chat, config_api, connectors, dashboard, expected_messages, groups, integrations, messages, production_auth, public, rules, sources, targets, vault, voice, webhooks
from backend.tts import TTSEngine

tts_engine: TTSEngine | None = None

START_TIME = time.time()

HERE = Path(__file__).resolve().parent.parent


@asynccontextmanager
async def lifespan(app):
    global tts_engine
    startup_problems = list(validate_startup()) + list(production_problems())
    if startup_problems:
        if settings.env.lower() == "production":
            raise RuntimeError(
                "invalid production configuration: " + "; ".join(startup_problems)
            )
        logging.getLogger("vigil.startup").warning(
            "Development configuration warnings: %s", " ".join(startup_problems)
        )
    tts_engine = TTSEngine()
    init_db()
    try:
        from backend.rls import enable_rls

        enable_rls(engine)
    except Exception:
        logging.getLogger("vigil.rls").exception("row level security setup failed")
    from backend.database import SessionLocal
    from backend.models import User

    from backend.routers import sources as sources_router

    db = SessionLocal()
    try:
        users_with_tokens = db.query(User).filter(
            User.telegram_bot_token.isnot(None),
            User.telegram_bot_token != ""
        ).all()
        user_entries = [(u.id, u.telegram_bot_token or "") for u in users_with_tokens]
    finally:
        db.close()

    # One getUpdates poller per bot token, and no more: Telegram terminates the
    # second poller on the same token with a 409 Conflict, which silently
    # stops message delivery for that bot.
    from backend.watchers.telegram_watcher import telegram_poll_plan
    start_env_watcher, users_to_poll = telegram_poll_plan(
        user_entries, settings.telegram_bot_token
    )

    # Cross-process guard: with several uvicorn workers every worker runs this
    # startup hook, so the poller for a bot token is elected through Redis.
    # Without it Telegram answers the second getUpdates with 409 Conflict and
    # the bot stops delivering messages.
    from backend.watchers import poller_lock

    _poller_locks: dict[str, str] = {}
    _poller_stop = poller_lock.StopFlag()

    if start_env_watcher:
        acquired, holder = poller_lock.acquire(settings.telegram_bot_token)
        if acquired:
            _poller_locks[settings.telegram_bot_token] = poller_lock.owner_id()
            try:
                await sources_router.init_telegram_bot()
            except Exception as exc:
                logger = __import__("logging").getLogger("vigil.main")
                logger.warning("Failed to start Telegram bot from env: %s", exc)
        else:
            logging.getLogger("vigil.main").info(
                "TELEGRAM_BOT_TOKEN poller owned by %s in this deployment - "
                "this worker does not poll it",
                holder,
            )
    elif settings.telegram_bot_token:
        logging.getLogger("vigil.main").info(
            "TELEGRAM_BOT_TOKEN is owned by a user - polling it only once, "
            "through the per-user watcher"
        )

    try:
        from backend.watchers.gmail_watcher import GmailWatcher
        if settings.gmail_oauth_client_id and settings.gmail_oauth_refresh_token:
            async def gmail_loop():
                watcher = GmailWatcher(
                    settings.gmail_oauth_client_id,
                    settings.gmail_oauth_client_secret,
                    settings.gmail_oauth_refresh_token,
                )
                while True:
                    try:
                        msgs = await watcher.poll()
                        for m in msgs:
                            await sources_router._save_and_broadcast(m)
                    except Exception as exc:
                        logging.getLogger("vigil.gmail").warning("gmail poll failed: %s", exc)
                    await asyncio.sleep(60)

            app.state.gmail_task = asyncio.create_task(gmail_loop())
    except Exception as exc:
        logger = __import__("logging").getLogger("vigil.main")
        logger.warning("Gmail watcher not started: %s", exc)

    for u in users_with_tokens:
        if u.id not in users_to_poll:
            logging.getLogger("vigil.main").warning(
                "Skipping Telegram watcher for user %s: another watcher already "
                "polls the same bot token",
                u.id,
            )
            continue
        try:
            from backend.routers.sources import user_telegram_watchers
            watcher = user_telegram_watchers.get(u.id)
            if watcher and watcher.get("running"):
                continue
            from backend.watchers.telegram_watcher import TelegramWatcher
            from backend.routers.sources import _save_and_broadcast, _tg_reply_handler, _verify_token
            async def _make_callback(uid=u.id):
                async def cb(msg: dict):
                    msg["user_id"] = uid
                    await _save_and_broadcast(msg, uid)
                return cb
            acquired, holder = poller_lock.acquire(u.telegram_bot_token)
            if not acquired:
                logging.getLogger("vigil.main").info(
                    "Telegram poller for user %s is owned by %s in this "
                    "deployment - this worker does not poll it",
                    u.id,
                    holder,
                )
                continue
            _poller_locks[u.telegram_bot_token] = poller_lock.owner_id()
            w = TelegramWatcher(u.telegram_bot_token)
            w.set_message_callback(await _make_callback())
            w.set_reply_handler(_tg_reply_handler)
            await w.start()
            # Report the real bot username instead of a placeholder: the
            # connector state has to stay truthful.
            bot_username = None
            try:
                info = await _verify_token(u.telegram_bot_token)
                if info:
                    bot_username = info.get("username")
            except Exception:
                bot_username = None
            user_telegram_watchers[u.id] = {
                "watcher": w,
                "running": True,
                "username": bot_username or f"user_{u.id}",
            }
        except Exception as exc:
            logger = __import__("logging").getLogger("vigil.main")
            logger.warning("Failed to resume Telegram bot for user %s: %s", u.id, exc)

    # Keep the poller locks alive for as long as this worker polls.
    async def _lock_heartbeat():
        while True:
            await asyncio.sleep(poller_lock.REFRESH_INTERVAL_SECONDS)
            for token, owner in list(_poller_locks.items()):
                if not poller_lock.refresh(token, owner):
                    _poller_locks.pop(token, None)

    heartbeat_task = asyncio.create_task(_lock_heartbeat())
    try:
        yield
    finally:
        heartbeat_task.cancel()
        for token, owner in list(_poller_locks.items()):
            poller_lock.release(token, owner)
        _poller_locks.clear()


app = FastAPI(title="Vigil", version="2.0.0", lifespan=lifespan)


def _cors_origins() -> list[str]:
    """Allowed browser origins.

    ``CORS_ORIGINS`` wins when it is set (comma separated). Otherwise the
    built-in development defaults are used. The native Android app is not a
    browser origin, so it is unaffected by this list.
    """
    configured = [origin.strip() for origin in settings.cors_origins.split(",") if origin.strip()]
    if configured:
        return configured
    return [
        "http://localhost:8080",
        "http://localhost:3000",
        "http://127.0.0.1:8080",
        "http://127.0.0.1:3000",
        "https://vigil-monitor-production.up.railway.app",
    ]

app.add_middleware(SecurityHeadersMiddleware)
app.add_middleware(BodySizeLimitMiddleware)
app.add_middleware(RateLimitMiddleware)
if settings.allowed_hosts:
    from starlette.middleware.trustedhost import TrustedHostMiddleware

    app.add_middleware(
        TrustedHostMiddleware,
        allowed_hosts=[h.strip() for h in settings.allowed_hosts.split(",") if h.strip()],
    )
if settings.force_https:
    from starlette.middleware.httpsredirect import HTTPSRedirectMiddleware

    app.add_middleware(HTTPSRedirectMiddleware)
app.add_middleware(
    CORSMiddleware,
    allow_origins=_cors_origins(),
    allow_origin_regex=r"https?://(localhost|127\.0\.0\.1|.*\.railway\.app)(:\d+)?$",
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "X-Requested-With"],
    allow_credentials=True,
)

app.include_router(auth.router)
app.include_router(admin.router)
app.include_router(production_auth.router)
app.include_router(messages.router)
app.include_router(groups.router)
app.include_router(rules.router)
app.include_router(dashboard.router)
app.include_router(sources.router)
app.include_router(targets.router)
app.include_router(chat.router)
app.include_router(config_api.router)
app.include_router(vault.router)
app.include_router(public.router)
app.include_router(webhooks.router)
app.include_router(expected_messages.router)
app.include_router(alerts.router)
app.include_router(call_messages.router)
app.include_router(integrations.router)
app.include_router(voice.router)
app.include_router(agents.router)
app.include_router(connectors.router)


@app.middleware("http")
async def request_context(request: Request, call_next):
    """Attach a request id, time the request and log without query or body."""
    request_id = request.headers.get("X-Request-ID") or uuid7_str()
    request.state.request_id = request_id
    started = time.perf_counter()
    begin_request()
    try:
        response = await call_next(request)
    except Exception:
        observe(
            request.method,
            route_label(request),
            500,
            time.perf_counter() - started,
        )
        raise
    duration_ms = (time.perf_counter() - started) * 1000
    observe(
        request.method,
        route_label(request),
        response.status_code,
        duration_ms / 1000,
    )
    response.headers["X-Request-ID"] = request_id
    logging.getLogger("vigil.http").info(
        "%s %s %s %.1fms",
        request.method,
        request.url.path,
        response.status_code,
        duration_ms,
    )
    return response


async def handle_app_error(request: Request, exc: AppError) -> JSONResponse:
    exc.request_id = getattr(request.state, "request_id", None)
    return JSONResponse(
        status_code=exc.status_code,
        content=exc.to_body(),
        headers=exc.headers or None,
    )


app.add_exception_handler(AppError, handle_app_error)


@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    logging.getLogger("vigil.http").exception("Unhandled error on %s", request.url.path)
    return JSONResponse(
        status_code=500,
        content={
            "error": {
                "code": "internal_error",
                "message": "Something went wrong.",
                "request_id": getattr(request.state, "request_id", None),
            }
        },
    )


@app.get("/healthz")
async def healthz():
    """Liveness: the process is up. No dependencies."""
    return {"status": "ok"}


@app.get("/readyz")
async def readyz():
    """Readiness: database (and Redis in production) reachable."""
    components: dict[str, str] = {}
    ready = True

    try:
        with engine.connect() as connection:
            connection.execute(text("SELECT 1"))
        components["database"] = "ok"
    except Exception:
        components["database"] = "unavailable"
        ready = False

    redis_status = _redis_status()
    components["redis"] = redis_status
    if settings.env.lower() == "production" and redis_status != "ok":
        ready = False

    status_code = 200 if ready else 503
    return JSONResponse(
        status_code=status_code,
        content={"status": "ready" if ready else "not_ready", "components": components},
    )


def _redis_status() -> str:
    if not settings.redis_url:
        return "not_configured"
    try:
        import redis

        client = redis.Redis.from_url(settings.redis_url, socket_connect_timeout=1)
        try:
            return "ok" if client.ping() else "unavailable"
        finally:
            client.close()
    except Exception:
        return "unavailable"


@app.get("/api/health")
async def health():
    """Public health probe — no auth required. Used by keep-alive cron and
    Flutter app to detect server reachability before attempting login."""
    from backend.routers.sources import user_telegram_watchers
    active_bots = sum(
        1 for v in user_telegram_watchers.values() if v.get("running")
    )
    rls = {"enabled": False, "dialect": engine.dialect.name, "tables": []}
    try:
        from backend.rls import rls_status

        rls = rls_status(engine)
    except Exception:
        logging.getLogger("vigil.rls").exception("could not read the rls status")
    from backend.llm_pool import llm_pool

    return {
        "status": "healthy",
        "version": "2.0.0",
        "uptime_seconds": int(time.time() - START_TIME),
        "database": engine.dialect.name,
        "active_telegram_bots": active_bots,
        "rls": rls,
        "model_pool": llm_pool.state(),
    }


@app.get("/api/ping")
async def ping():
    """Ultra-lightweight keep-alive for Railway free tier (no auth)."""
    return {"ok": True}


@app.get("/metrics", include_in_schema=False)
async def metrics():
    """Prometheus exposition endpoint (scrape target for the exporter)."""
    if not settings.metrics_enabled:
        return Response(status_code=404, content="metrics disabled")
    return Response(content=render_metrics(), media_type="text/plain; version=0.0.4")


@app.get("/api/tts")
async def text_to_speech(
    text: str = Query(..., min_length=1, max_length=1000),
    voice: str = Query("af_heart"),
    current_user=Depends(get_current_user),
):
    if tts_engine is None:
        return Response(status_code=503, content="TTS not ready")
    audio = await tts_engine.synthesize(text, voice=voice)
    if audio is None:
        return Response(
            status_code=503, content="TTS unavailable (kokoro models not installed? run fetch_kokoro_models)"
        )
    return Response(content=audio, media_type="audio/wav")


class SetVoiceRequest(BaseModel):
    voice: str


@app.get("/api/tts/voices")
async def list_voices(current_user=Depends(get_current_user)):
    if tts_engine is None:
        return JSONResponse(status_code=503, content={"error": "TTS not ready"})
    voices = await tts_engine.list_voices()
    grouped: dict[str, list[dict]] = {}
    for v in voices:
        key = v["locale"]
        if key not in grouped:
            grouped[key] = []
        grouped[key].append(v)
    return {"voices": voices, "grouped": grouped, "current": tts_engine.voice}


@app.post("/api/tts/voice")
async def set_voice(
    body: SetVoiceRequest,
    current_user=Depends(get_current_user),
):
    if tts_engine is None:
        return JSONResponse(status_code=503, content={"error": "TTS not ready"})
    tts_engine.set_voice(body.voice)
    return {"ok": True, "voice": body.voice}


@app.get("/api/tts/priority")
async def priority_tts(
    group: str = Query(""),
    sender: str = Query(""),
    text: str = Query(..., min_length=1, max_length=500),
    summary: str = Query(""),
    current_user=Depends(get_current_user),
):
    if tts_engine is None:
        return Response(status_code=503, content="TTS not ready")
    read_text = summary or f"Priority message from {sender} in {group}. {text[:200]}"
    audio = await tts_engine.synthesize(read_text[:500])
    if audio is None:
        return Response(status_code=503, content="TTS unavailable")
    return Response(content=audio, media_type="audio/wav")


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    from backend.websocket_manager import ws_manager

    token = websocket.query_params.get("token")
    if not token:
        authorization = websocket.headers.get("authorization", "")
        scheme, _, header_token = authorization.partition(" ")
        if scheme.lower() == "bearer":
            token = header_token
    if not token:
        await websocket.close(code=4401, reason="Authentication required")
        return
    try:
        user_id = decode_token(token)["user_id"]
    except Exception:
        await websocket.close(code=4401, reason="Invalid token")
        return

    await ws_manager.connect(websocket, user_id)
    try:
        while True:
            await websocket.receive_text()
    except Exception:
        ws_manager.disconnect(websocket, user_id)
