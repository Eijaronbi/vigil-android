from pathlib import Path

from pydantic_settings import BaseSettings

HERE = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    database_url: str = "sqlite:///./message_monitor.db"
    telegram_bot_token: str = ""
    telegram_chat_id: str = ""
    discord_bot_token: str = ""
    whatsapp_access_token: str = ""
    whatsapp_phone_number_id: str = ""
    whatsapp_verify_token: str = ""
    whatsapp_app_secret: str = ""
    # Baileys Node sidecar (web.whatsapp-style device link, human-like).
    wa_bridge_url: str = "http://127.0.0.1:3200"
    # Public/base URL the Baileys sidecar uses to POST inbound messages back to
    # the backend (e.g. http://10.186.223.248:8002). Leave empty for localhost.
    wa_webhook_base: str = ""
    gmail_oauth_client_id: str = ""
    gmail_oauth_client_secret: str = ""
    gmail_oauth_refresh_token: str = ""
    groq_api_key: str = ""
    groq_model: str = "qwen/qwen3.8-27b"
    openrouter_api_key: str = ""
    openrouter_model: str = "meta-llama/llama-3.2-3b-instruct:free"
    openrouter_base_url: str = "https://openrouter.ai/api/v1"
    openai_api_key: str = ""
    openai_model: str = "gpt-4o-mini"
    openai_base_url: str = "https://api.openai.com/v1"
    # GMI Cloud (gmicloud.ai) â€” OpenAI-compatible. MiniMaxAI/MiniMax-M3 is free
    # on the 14-day unlimited plan. Preferred provider when the key is set.
    gmi_api_key: str = ""
    gmi_model: str = "MiniMaxAI/MiniMax-M3"
    gmi_base_url: str = "https://api.gmi-serving.com/v1"
    # NVIDIA NIM — OpenAI-compatible, the provider that actually answers today.
    vigil_llm_provider: str = ""
    vigil_llm_model: str = ""
    vigil_llm_base_url: str = ""

    def preferred_llm(self) -> dict | None:
        """Explicit NVIDIA profile. Never forward its credential to other origins."""
        if self.vigil_llm_provider.strip().lower() != "nvidia" or not self.nvidia_api_key.strip():
            return None
        url = self.vigil_llm_base_url.strip().rstrip("/")
        model = self.vigil_llm_model.strip()
        if not model or url != "https://integrate.api.nvidia.com/v1":
            return None
        return {"name": "nvidia", "api_key": self.nvidia_api_key.strip(),
                "model": model, "base_url": url}

    def scoring_chain(self, *fallbacks: str) -> list[dict]:
        providers = []
        primary = self.preferred_llm()
        if primary:
            providers.append({"key": primary["api_key"], "model": primary["model"], "url": primary["base_url"]})
        for name in fallbacks:
            key = getattr(self, name + "_api_key")
            if key:
                url = "https://api.groq.com/openai/v1" if name == "groq" else getattr(self, name + "_base_url")
                providers.append({"key": key, "model": getattr(self, name + "_model"), "url": url})
        return providers

    nvidia_api_key: str = ""
    nvidia_model: str = "minimaxai/minimax-m3.1-flash"
    nvidia_base_url: str = "https://integrate.api.nvidia.com/v1"
    # A second NVIDIA key gets its own request bucket, so two keys are twice
    # the capacity for the same account set.
    nvidia_api_key_2: str = ""
    # The fast model for anything a person is waiting for: routing, planning,
    # chat. Measured around one second on the free tier.
    nvidia_fast_model: str = "nvidia/nemotron-3.5-bolt-e4b"
    # Assistant model used for interpretation and planning on the same key.
    nvidia_assistant_model: str = "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning"
    nvidia_fast_timeout_ms: int = 45000
    nvidia_deep_timeout_ms: int = 150000
    importance_threshold: int = 6
    digest_interval_minutes: int = 30
    daily_report_time: str = "08:00"
    ws_port: int = 8765
    redis_url: str = "redis://localhost:6379/0"
    monad_rpc_url: str = "https://mainnet-rpc.monad.xyz"
    monad_explorer_url: str = "https://monadscan.com"
    monad_chain_id: int = 143
    contract_address: str = ""
    wallet_private_key: str = ""
    auth_password: str = "vigil"
    jina_api_key: str = ""
    serper_api_key: str = ""
    bing_api_key: str = ""
    assemblyai_api_key: str = ""

    google_oauth_client_id: str = ""
    google_oauth_client_secret: str = ""
    github_oauth_client_id: str = ""
    github_oauth_client_secret: str = ""
    jwt_secret_key: str = ""
    jwt_algorithm: str = "HS256"
    jwt_expire_hours: int = 72

    # Clerk owns production identity. Backend verification uses the publishable
    # key only to derive the Frontend API/JWKS URLs; the secret key is never
    # embedded in a client or used as a JWT HMAC secret.
    clerk_publishable_key: str = ""
    clerk_secret_key: str = ""
    clerk_issuer: str = ""
    clerk_jwks_url: str = ""
    clerk_authorized_parties: str = ""

    smtp_host: str = ""
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = "noreply@vigil-monitor.app"

    # --- Production runtime (docs/production/BACKEND.md Â§2.3) ---------------
    env: str = "development"
    app_base_url: str = "http://localhost:8002"
    log_level: str = "INFO"
    sentry_dsn: str = ""
    cors_origins: str = ""

    database_pool_size: int = 5
    database_max_overflow: int = 10
    celery_broker_url: str = ""
    celery_result_backend: str = ""

    jwt_issuer: str = "vigil-api"
    access_token_ttl: int = 900
    refresh_token_ttl: int = 2_592_000
    argon2_time_cost: int = 3
    argon2_memory_cost: int = 65_536
    argon2_parallelism: int = 4

    secrets_kek: str = ""
    secrets_kek_version: int = 1

    groq_router_model: str = ""
    groq_planner_model: str = ""
    llm_timeout_ms: int = 2500
    llm_max_tokens: int = 200
    llm_daily_budget_usd: float = 5.0

    connector_egress_allowlist: str = ""
    device_pairing_insecure: bool = False

    rate_limit_default: int = 120
    rate_limit_ingest: int = 600
    rate_limit_llm: int = 60
    rate_limit_admin: int = 600
    rate_limit_free_auth: int = 6
    rate_limit_clerk_auth: int = 12
    rate_limit_admin_auth: int = 5
    max_upload_mb: int = 10

    # One shared model allowance for everybody. Free accounts and signed in
    # accounts draw from the same pool, because the provider is the limit and
    # not the person. The pool is fair per person, so one loud caller cannot
    # take the whole allowance.
    llm_shared_limit: int = 40
    llm_shared_limit_admin: int = 80
    llm_shared_window: int = 60
    llm_shared_per_user: int = 4
    llm_queue_timeout: float = 25.0
    llm_queue_poll: float = 0.25

    # Admin space: a separate password that opens the richer, unlimited
    # surface. It is never the account password and never ships in a client.
    admin_password: str = ""

    # Postgres row level security for user owned tables. Off by default; when
    # on, every request sets app.current_user_id and the database itself
    # refuses rows that belong to somebody else.
    enable_rls: bool = False

    database_pool_recycle: int = 1800
    database_pool_timeout: int = 30

    allowed_hosts: str = ""
    force_https: bool = False
    metrics_enabled: bool = True

    model_config = {"env_file": HERE / ".env", "env_file_encoding": "utf-8", "extra": "ignore"}


settings = Settings()

if settings.jwt_secret_key and len(settings.jwt_secret_key.encode("utf-8")) < 32:
    import logging
    logging.getLogger("vigil.config").warning(
        "JWT_SECRET_KEY is only %d bytes. Generate a 32+ byte key for production security.",
        len(settings.jwt_secret_key.encode("utf-8")),
    )



def production_problems() -> list[str]:
    """Configuration problems that must be empty before serving production traffic."""
    if settings.env.lower() != "production":
        return []
    problems: list[str] = []
    if not settings.jwt_secret_key or len(settings.jwt_secret_key.encode("utf-8")) < 32:
        problems.append("JWT_SECRET_KEY must be set and at least 32 bytes")
    if settings.auth_password == "vigil":
        problems.append("AUTH_PASSWORD must be changed from the default")
    if not settings.database_url.startswith("postgresql"):
        problems.append("DATABASE_URL must point at Postgres")
    if not settings.secrets_kek:
        problems.append("SECRETS_KEK must be set so vault secrets are encrypted at rest")
    if not settings.redis_url:
        problems.append("REDIS_URL is required for distributed rate limiting")
    if not settings.cors_origins:
        problems.append("CORS_ORIGINS must list the allowed browser origins")
    return problems
