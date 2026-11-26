# BACKEND — Build and Operations Guide

Status: build-ready
Stack: FastAPI (Python 3.12+), Postgres 16, Redis 7, Celery, Docker
Related: `01-ARCHITECTURE.md`, `02-DATA-MODEL.md`, `03-API-CONTRACTS.md`

---

## 1. Target repository layout

```
backend/
  main.py                  app factory, lifespan, router mounting
  core/
    config.py              pydantic-settings; fails fast on unsafe defaults
    logging.py             structured JSON logging
    errors.py              error taxonomy -> HTTP mapping
    ids.py                 uuid7/uuid4 helpers
    time.py                utc clock injection for tests
  db/
    session.py             async engine, session factory, tenant context
    base.py                declarative base, mixins
    migrations/            Alembic versions
  auth/                    users, sessions, devices, api keys
  tenancy/                 orgs, memberships, roles, rls guard
  connectors/
    registry.py            manifest validation + catalog
    runtime.py             polling, webhook, auth, mapping, retries
    crypto/                ramp provider adapters
  ingest/                  webhook receivers, poll scheduler, dedupe
  messages/                groups, messages, search, digests
  classifier/              rules, llm_scorer, explainability
  alerts/                  thresholds, quiet hours, dispatch
  voice/                   normalization, tier routing, tool validation
  agent/                   sessions, skills, planner, confirmations
  ramp/                    quotes, orders, limits, reconciliation
  vault/                   merkle, attestation
  billing/                 plans, entitlements, usage
  audit/                   append-only events, export
  workers/                 celery app + task modules
  api/                     routers (thin), dependencies, middleware
  schemas/                 pydantic request/response models
tests/
  unit/ integration/ contract/ fixtures/
```

Rules:
- `api/` contains no business logic. It validates input, calls a module service and
  maps the result.
- Modules never import `api/`.
- One module owns each table's writes. Other modules read through a service call.
- No `print()`. Use the logger. No secret, message body or PIN in logs.

---

## 2. Runtime

### 2.1 Processes

| Process | Command | Scale |
|---|---|---|
| API | `uvicorn backend.main:app --host 0.0.0.0 --port 8002` | 2+ replicas behind a load balancer |
| Worker | `celery -A backend.workers.celery_app worker -Q ingest,classify,dispatch,agent,ramp --concurrency=4` | Autoscale by queue depth |
| Beat | `celery -A backend.workers.celery_app beat` | Exactly one replica |
| Migrate | `alembic upgrade head` | Pre-deploy job, not on API start |

### 2.2 Startup checks

Refuse to start in production when any of these is true:
- `AUTH_PASSWORD` is unset, equals `vigil`, or is shorter than 12 characters.
- `JWT_SECRET_KEY` is unset or shorter than 32 bytes.
- `DATABASE_URL` points at SQLite.
- `ENV=production` and `CORS_ORIGINS` contains `*`.
- `ENV=production` and `DEVICE_PAIRING_INSECURE=true`.

### 2.3 Configuration

Environment names only. Values live in `.env` or the platform secret store.

| Group | Variables |
|---|---|
| Core | `ENV`, `APP_BASE_URL`, `API_PORT`, `LOG_LEVEL`, `SENTRY_DSN` |
| Database | `DATABASE_URL`, `DATABASE_POOL_SIZE`, `DATABASE_MAX_OVERFLOW` |
| Redis | `REDIS_URL`, `CELERY_BROKER_URL`, `CELERY_RESULT_BACKEND` |
| Auth | `JWT_SECRET_KEY`, `JWT_ISSUER`, `ACCESS_TOKEN_TTL`, `REFRESH_TOKEN_TTL`, `AUTH_PASSWORD`, `ARGON2_TIME_COST` |
| Encryption | `SECRETS_KEK`, `SECRETS_KEK_VERSION` |
| LLM | `GROQ_API_KEY`, `GROQ_ROUTER_MODEL`, `GROQ_PLANNER_MODEL`, `LLM_TIMEOUT_MS`, `LLM_MAX_TOKENS`, `LLM_DAILY_BUDGET_USD` |
| Connectors | `TELEGRAM_BOT_TOKEN`, `GMAIL_OAUTH_CLIENT_ID`, `GMAIL_OAUTH_CLIENT_SECRET`, `DISCORD_BOT_TOKEN`, `JINA_API_KEY`, `CONNECTOR_EGRESS_ALLOWLIST` |
| Crypto | `RAMP_PRIMARY_PROVIDER`, `RAMP_SANDBOX`, `<PROVIDER>_API_KEY`, `<PROVIDER>_WEBHOOK_SECRET` |
| Vault | `MONAD_RPC_URL`, `MONAD_CHAIN_ID`, `VAULT_CONTRACT_ADDRESS`, `VAULT_PRIVATE_KEY` |
| Mail | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM` |
| Limits | `RATE_LIMIT_DEFAULT`, `RATE_LIMIT_INGEST`, `RATE_LIMIT_LLM`, `MAX_UPLOAD_MB` |

`VAULT_PRIVATE_KEY` is the only signing key in the system. It never leaves the
worker environment and is never used for user funds.

---

## 3. Request lifecycle

1. Middleware assigns `request_id`, starts a timer and opens a DB session.
2. Auth dependency resolves the user from `Authorization: Bearer` or device token.
3. Tenancy dependency resolves the active tenant and executes
   `SET LOCAL app.tenant_id = '<uuid>'` inside the transaction.
4. Router validates with a Pydantic model, calls the module service, returns a typed
   response.
5. Errors map through `core/errors.py` to a stable shape:

```json
{"error": {"code": "connector_auth_failed", "message": "Telegram rejected the token", "request_id": "..."}}
```

6. Audit middleware records mutating routes (actor, action, subject, result) without
   payload bodies.

---

## 4. Jobs

| Queue | Job | Trigger | Idempotency |
|---|---|---|---|
| `ingest` | `poll_connector(instance_id)` | Beat schedule per connector | `(instance_id, window_start)` |
| `ingest` | `process_webhook(delivery_id)` | Webhook receiver | `delivery_id` unique |
| `classify` | `classify_message(message_id)` | After insert | `message_id` |
| `dispatch` | `dispatch_alert(alert_id)` | After insert | `(alert_id, channel)` |
| `dispatch` | `send_digest(tenant_id, user_id)` | Beat | `(user_id, period_start)` |
| `agent` | `plan_step(session_id)` | Agent loop | `(session_id, step_index)` |
| `ramp` | `refresh_order(order_id)` | Beat + webhook fallback | `(order_id, status_version)` |
| `ramp` | `reconcile(provider, day)` | Daily | `(provider, day)` |
| `vault` | `commit_batch(tenant_id)` | Daily / threshold | `(tenant_id, batch_no)` |

Retry policy: exponential backoff with jitter, max 5 attempts for transient errors;
no retry for 4xx auth/validation errors. Dead-letter queue per queue, inspected by
an admin endpoint and an alert.

---

## 5. Connector runtime

1. Load manifest, validate against `connector-manifest.schema.json`.
2. Resolve credential (envelope-decrypted in memory only).
3. Build request: base URL + path + query + headers + body mapping.
4. Apply SSRF guard: scheme allowlist, host allowlist, DNS resolution check against
   private ranges, no redirects to new hosts.
5. Execute with timeout, capture status, body hash and selected fields.
6. Map response to `ConnectorEvent` via JMESPath. Reject if required fields missing.
7. Insert with idempotency key; enqueue downstream work.
8. Update health: `ok`, `degraded`, `auth_failed`, `rate_limited`, `revoked`.

No connector-specific Python is required for a new HTTP source. Crypto providers and
first-party OAuth flows are the exception: they implement the provider interface in
`connectors/crypto/` or `connectors/first_party/`.

Current build (2026-10-26): `backend/integrations/` implements steps 2-8 for five
registered connectors with Python manifests, Telegram-style headers where needed,
and write approvals. There is no manifest schema loader, OpenAPI import, MCP client,
webhook verifier, polling scheduler or Celery worker for connectors yet. Execution
is in the API process. See `07-CONNECTORS.md` 1.1 for the exact boundary.

---

## 6. LLM gateway

`voice/llm_gateway.py` exposes:

```python
async def tool_call(
    messages: list[dict],
    tools: list[ToolSpec],
    model: str,
    timeout_ms: int,
    max_tokens: int,
) -> ToolCallResult
```

- Normalizes Groq's OpenAI-compatible response into `ToolCallResult`.
- Rejects unknown tool names, missing required args and extra args unless the schema
  allows them.
- Enforces a per-tenant token budget and a per-minute rate limit.
- Records model, tokens, latency and outcome (never prompt text) in metrics.
- Falls back to `None` on timeout; the router then uses T0/T1 or asks one question.
- Tests use `FakeLLMGateway` that returns scripted tool calls.

Screen OCR is not routed through this gateway. It runs on-device and copies to the
clipboard without a backend request. A future optional vision-analysis path could add
an OpenAI-compatible vision provider (for example NVIDIA NIM at
`https://integrate.api.nvidia.com/v1`), but it requires `NVIDIA_API_KEY`, a pinned
model, explicit user consent, and a retention policy. It is not implemented or enabled
in this build, and GMI/Groq/OpenRouter were not usable for vision on 2026-10-27
(429/402/401).

---

## 7. Database and migrations

- Alembic is the only way to change schema in deployed environments.
- `schema.sql` in this folder is generated from the initial migration and used for
  review and fresh installs.
- Every migration is reversible or explicitly marked irreversible with a backup
  step.
- Long migrations run online (add nullable column, backfill in batches, then set NOT
  NULL).
- RLS policies are part of migrations, not a manual step.
- Seeds: plans, connector catalog, capability registry, crypto provider metadata.

Common commands:

```bash
alembic upgrade head
alembic revision --autogenerate -m "add ramp orders"
python -m backend.scripts.seed
python -m backend.scripts.check_rls
```

---

## 8. Local development

> The copy-paste commands live in **13-BACKEND-RUNBOOK.md** — that file
> matches the code that exists today. The block below is the target state and
> still needs `docker-compose.yml` and a `backend/workers` package.

```bash
# Target state (not yet in this repo):
docker compose up -d postgres redis        # no compose file exists yet
celery -A backend.workers.celery_app worker -Q ingest,classify,dispatch -l info

# Works today:
python -m venv .venv && .venv/Scripts/activate
pip install -r backend/requirements.txt
python -m uvicorn backend.main:app --reload --port 8002   # SQLite, no migration needed
alembic upgrade head                                      # Postgres only: applies schema.sql
pytest -q
```

The Android emulator is unusable on the owner's machine (no VT-x). Use a physical
device over adb. The phone reaches a LAN backend at the host's IPv4 on port 8002.

---

## 9. Testing and CI

Pipeline stages:

1. `ruff check` + `ruff format --check`.
2. `mypy` on `backend/` (strict for domain modules).
3. `pytest -q` with Postgres and Redis service containers.
4. RLS isolation test: two tenants, every table, zero cross-reads.
5. Contract test: OpenAPI schema matches `03-API-CONTRACTS.md` examples.
6. Connector manifest schema tests.
7. Security scan: `pip-audit`, secret scan, SSRF unit tests.
8. Docker build + boot smoke (`/healthz`, `/readyz`).
9. Flutter job: `flutter analyze` + `flutter test` (separate workflow).

Merge requires all stages green. No direct pushes to `main`.

---

## 10. Production deployment

- Container image built once, deployed by digest.
- Migrations run as a pre-deploy job; API starts only after success.
- Health endpoints:
  - `GET /healthz` — process alive, no dependencies.
  - `GET /readyz` — DB and Redis reachable, migrations current.
- Rolling deploy with two healthy replicas minimum.
- Secrets from the platform secret store, never baked into the image.
- Backups: Postgres PITR, daily logical dump, restore drill monthly.
- Retention: messages per plan; raw connector events 7 days; audit 1 year; artifacts
  24 hours unless the user exports.

---

## 11. Migration from the current codebase

Order matters; each step keeps the app runnable.

1. Add Postgres and Alembic; create the schema in `schema.sql`.
2. Introduce `tenancy` and a default tenant for the owner; map existing rows.
3. Move `models.py` tables to module-owned models; keep API paths stable.
4. Replace global watcher dicts with `connector_instances` rows.
5. Move classifier calls behind `llm_gateway`; keep rules as-is.
6. Add device pairing and scoped device tokens; keep the admin password path for
   local bootstrap.
7. Migrate the Flutter client to `/api/v2` while `/api` remains a compatibility
   shim for one release.
8. Delete SQLite code paths and the mock client fallback.

Compatibility rules:
- Existing endpoints keep their paths until the app ships a version that no longer
  calls them.
- Response shapes only gain fields; removals require a version bump.
- The Flutter `LiveApiClient` is updated in the same release as any breaking change.
