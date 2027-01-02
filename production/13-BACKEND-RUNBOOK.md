# 13 — Backend Runbook (executable)

Everything in this file was checked against the code in
`VIGIL/Hackathon/backend`. Commands marked **[verified]** were run on this
machine on 2026-11-03. Commands marked **[needs Docker/Postgres]** could not
be executed here because neither Docker nor Postgres is installed — they are
written against the real `alembic`/`schema.sql` code path, not a guess.

`BACKEND.md` is the target-state design. This file is what you actually type.

---

## 0. Which commands are real

| Documented elsewhere | Reality in this repo |
|---|---|
| `alembic upgrade head` | **Real.** `alembic.ini` → `backend/db/migrations`, revision `0001_initial` applies `production/schema.sql`. Postgres only. |
| `python -m backend.scripts.init_db` | **Real.** Same schema, applied directly (no Alembic). Postgres only. |
| `docker compose up -d postgres redis` | The development Compose file runs the API only; supply external Postgres and Redis for production. |
| `celery -A backend.workers.celery_app worker` | **No `backend/workers` package.** Celery is in `requirements.txt` but no worker app is wired up yet. Do not run this. |
| `python -m backend.scripts.seed` / `check_rls` | **Do not exist.** The only script is `init_db.py`. |
| `uvicorn backend.main:app --port 8002` | **Real.** |
| `GET /healthz`, `GET /readyz`, `GET /api/health` | **Real.** |

---

## 1. Demo / local run (SQLite) **[verified]**

```powershell
cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r backend\requirements.txt
Copy-Item .env.example .env       # then edit .env (see §2)
python -m uvicorn backend.main:app --host 127.0.0.1 --port 8002
```

Notes:
- `.env` is read automatically (`backend/config.py` → `model_config.env_file`).
- **Startup takes ~40 s** the first time: the Telegram watcher is initialised
  before the app starts serving. That is normal, not a hang.
- **Only ONE uvicorn may run on a port.** A stale instance serves old code and
  makes Telegram report `terminated by other getUpdates request` (409). On
  Windows this is worse than on Linux: uvicorn sets `SO_REUSEADDR`, so a second
  process can *hijack* the port instead of refusing to bind, and requests then
  land on either instance at random. Check before you start:

```powershell
Get-CimInstance Win32_Process |
  Where-Object { $_.Name -eq 'python.exe' -and $_.CommandLine -like '*uvicorn*' } |
  Select-Object ProcessId, CreationDate
```

Health checks **[verified]**:

```powershell
(Invoke-WebRequest http://127.0.0.1:8002/healthz).Content      # {"status":"ok"}
(Invoke-WebRequest http://127.0.0.1:8002/readyz).Content       # {"status":"ready",...}
(Invoke-WebRequest http://127.0.0.1:8002/api/health).Content    # engine + active telegram bots
(Invoke-WebRequest http://127.0.0.1:8002/api/ping).Content
```

Admin login (the path the Android app uses) **[verified]**:

```powershell
$pw = (Get-Content .env | Select-String '^AUTH_PASSWORD=').ToString().Split('=',2)[1].Trim()
$token = (Invoke-RestMethod -Uri http://127.0.0.1:8002/api/auth/admin-login `
    -Method Post -ContentType 'application/json' -Body (@{password=$pw}|ConvertTo-Json)).access_token
"token length: $($token.Length)"   # never print the token itself
```

---

## 2. `.env` — the values that actually matter

Copy `.env.example` and set at minimum:

```ini
AUTH_PASSWORD=<at least 12 characters, not "vigil">
JWT_SECRET_KEY=<32+ random bytes>          # python -c "import secrets; print(secrets.token_hex(32))"
GROQ_API_KEY=<your key>
GROQ_MODEL=qwen/qwen3.8-27b                # verified working on 2026-11-03
TELEGRAM_BOT_TOKEN=<bot token>              # optional global fallback
TELEGRAM_CHAT_ID=<chat id>                  # optional global fallback
```

Generate secrets:

```powershell
python -c "import secrets; print(secrets.token_urlsafe(24))"   # AUTH_PASSWORD
python -c "import secrets; print(secrets.token_hex(32))"        # JWT_SECRET_KEY
python -c "import secrets; print(secrets.token_hex(32))"        # SECRETS_KEK
```

Provider reality (2026-11-03): **Groq works**, GMI returns 402 (no balance),
OpenRouter returns 401 (invalid key). The chain is Groq-first with failover,
so a broken second provider does not break the product — but only Groq
answers today.

---

## 3. Production database (Postgres) **[needs Docker/Postgres]**

```bash
# 1. Postgres 16 (the schema targets PostgreSQL 16)
createdb vigil
psql -c "CREATE USER vigil WITH PASSWORD 'CHANGE_ME';"
psql -c "GRANT ALL ON DATABASE vigil TO vigil;"

# 2. Point the app at it
export DATABASE_URL='postgresql+psycopg://vigil:CHANGE_ME@localhost:5432/vigil'

# 3. Apply the schema (tables, indexes, RLS policies, append-only triggers)
alembic upgrade head
#   equivalent, without Alembic:
#   python -m backend.scripts.init_db
```

`production/schema.sql` is the canonical schema (35 KB) and is what
revision `0001_initial` applies. It creates the RLS policies and the
`app_current_tenant()` function.

Redis is required for `/readyz` to pass in production (`backend/main.py`):

```ini
REDIS_URL=redis://localhost:6379/0
```

---

## 4. Production configuration gate

`backend/core/startup.py` **refuses to start** when `ENV=production` and any
of these are wrong:

| Variable | Requirement |
|---|---|
| `AUTH_PASSWORD` | ≥ 12 chars, not in {``, `vigil`, `password`, `changeme`} |
| `JWT_SECRET_KEY` | ≥ 32 bytes |
| `DATABASE_URL` | must NOT be `sqlite://…` |
| `CORS_ORIGINS` | must not contain `*` |
| `DEVICE_PAIRING_INSECURE` | must be `false` |
| `SECRETS_KEK` | must be set (encrypts connector credentials) |

In development the same checks are logged as warnings and never block you.

Minimum production `.env`:

```ini
ENV=production
APP_BASE_URL=https://vigil.example.com
AUTH_PASSWORD=...
JWT_SECRET_KEY=...
SECRETS_KEK=...
DATABASE_URL=postgresql+psycopg://vigil:...@db:5432/vigil
REDIS_URL=redis://redis:6379/0
CORS_ORIGINS=https://vigil.example.com
DEVICE_PAIRING_INSECURE=false
LOG_LEVEL=INFO
```

---

## 5. Running it as a service

### systemd (Linux VPS)

```ini
# /etc/systemd/system/vigil.service
[Unit]
Description=Vigil backend
After=network.target postgresql.service redis-server.service

[Service]
Type=simple
User=vigil
WorkingDirectory=/opt/vigil/Hackathon
EnvironmentFile=/opt/vigil/Hackathon/.env
ExecStart=/opt/vigil/Hackathon/.venv/bin/uvicorn backend.main:app --host 127.0.0.1 --port 8002 --workers 2
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now vigil
sudo systemctl status vigil
sudo journalctl -u vigil -f
```

> **One poller per bot token.** Two uvicorn workers are fine because
> `telegram_poll_plan()` assigns each distinct bot token to exactly one
> worker. But the *same* token must never be polled twice — that is what
> caused the 409 conflicts.

### nginx + TLS

```nginx
server {
  listen 443 ssl http2;
  server_name vigil.example.com;
  ssl_certificate     /etc/letsencrypt/live/vigil.example.com/fullchain.pem;
  ssl_certificate_key /etc/letsencrypt/live/vigil.example.com/privkey.pem;

  location / {
    proxy_pass http://127.0.0.1:8002;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_read_timeout 120s;      # WebSocket / SSE
  }
}
```

### Fly.io (the repo already ships `fly.toml`)

```bash
fly launch --copy-config --no-deploy
fly secrets set AUTH_PASSWORD=... JWT_SECRET_KEY=... SECRETS_KEK=... DATABASE_URL=... GROQ_API_KEY=...
fly deploy
fly secrets list        # names only — never print values
```

`fly.toml` currently has `min_machines_running = 0` and `auto_stop_machines
= false`. For a grant demo where the phone must always reach the server, set
`min_machines_running = 1`, otherwise the app wakes to a cold start.

The `Dockerfile` exposes `8080` and runs
`uvicorn backend.main:app --host 0.0.0.0 --port 8080` — that matches
`fly.toml`'s `internal_port = 8080`.

---

## 6. Pointing the Android app at the backend

```powershell
adb install -r vigil-app\build\app\outputs\flutter-apk\app-release.apk
adb reverse tcp:8002 tcp:8002        # phone -> this machine, loopback
```

In the app: **Server URL = `http://127.0.0.1:8002`** and sign in with the
`AUTH_PASSWORD` value.

Cleartext HTTP is allowed **only** for `127.0.0.1`, `localhost`, `10.0.2.2`
and the demo LAN address (`network_security_config.xml`). A real deployment
must use HTTPS — the app refuses plain HTTP to any other host.

For a LAN demo instead of adb reverse, use the host's IPv4 (e.g.
`http://10.212.224.248:8002`) and bind uvicorn to `0.0.0.0`.

---

## 7. Before you call it "production ready"

```powershell
cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon
python -m pytest -q                      # 154 passed
python -m ruff check backend tests       # All checks passed!
python -m compileall backend              # clean
cd vigil-app; flutter analyze; flutter test   # No issues found! / 196 passed
```

Still open (honest list):

1. **GMI 402 / OpenRouter 401** — only Groq answers. Top up or replace the key.
2. **Postgres + Alembic + RLS unverified here** — no Docker/Postgres on this
   machine. Run §3 on a real database before claiming multi-tenancy works.
3. **Celery workers are not wired up** — `requirements.txt` has celery, but
   there is no `backend/workers` package, so the documented worker command
   would fail. Use the in-process loop until that exists.
4. **No Docker compose file** — the deployment recipes assume a host-managed
   Postgres/Redis.
5. **In-app approval UI** for connector actions is not built (the backend
   approvals exist).

---

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `terminated by other getUpdates request` (409) | two pollers on one bot token | keep one uvicorn per token; `telegram_poll_plan()` handles the built-in case |
| Windows only: two uvicorns both "work" on port 8002 | uvicorn sets `SO_REUSEADDR`, so on Windows the second process can **hijack** the port instead of failing to bind | check the process list before starting: `Get-CimInstance Win32_Process \| ? { $_.Name -eq 'python.exe' -and $_.CommandLine -like '*uvicorn*' }` — exactly one line must come back |
| App says "AI service unavailable" | no working provider | check `GROQ_API_KEY`; the chain is Groq-first |
| App cannot reach the server on Android 9+ | cleartext blocked | use `adb reverse` + `127.0.0.1`, or HTTPS |
| Startup hangs ~40 s | Telegram watcher initialises first | expected; wait for `/healthz` |
| `Unsafe production configuration: …` | §4 gate failed | fix the named variable |
| `/readyz` fails in production | Redis unreachable | set `REDIS_URL` |

## Repository deploy path (2027-01-02; supersedes older setup details)

- Linux x86-64, Python 3.12: `bash tools/setup-backend.sh` from root creates `.venv` with `backend/requirements.lock`. Use `PATH="$PWD/.venv/bin:$PATH" bash tools/ci/backend_smoke.sh` for a temporary SQLite probe or `.venv/bin/python -m uvicorn backend.main:app --host 127.0.0.1 --port 8002`. Run `.venv/bin/python -m pytest -q tests --ignore=tests/test_e2e_live.py` for offline verification. Do not reuse old virtual environments or assume processes survive.
- Docker Compose v2 with optional env-file support: `docker compose up --build --wait` (development only). SQLite persists in `vigil-data`. `docker compose down` retains the volume. Do not expose this development configuration externally.
- Production: prepare an x86-64 Linux Docker host, restricted deploy account, private directory such as `/srv/vigil`, TLS reverse proxy to `127.0.0.1:8002` with WebSocket support, PostgreSQL and Redis reachable from Docker. Docker access is privileged. Back up and review schema changes before merging: startup initializes the app schema. Canonical migrations are separately reviewed, not auto-applied by CI.
- Create `backend.env` on the host in that directory (mode 600, owned by deploy user; never commit). Configure `DATABASE_URL` (`postgresql+psycopg://`), `REDIS_URL`, `CORS_ORIGINS` (specific origins), strong unique `AUTH_PASSWORD`, `JWT_SECRET_KEY` (at least 32 bytes), `SECRETS_KEK`, `DEVICE_PAIRING_INSECURE=false`, and PRD §8.11's four provider variables. Deployment forces `ENV=production`. Configure connector credentials and the Baileys sidecar separately. CI secrets do not provision the host environment.
- Protect main and review workflow changes. Set repository secrets `BACKEND_HOST` (DNS name or IPv4), `BACKEND_SSH_USER`, `BACKEND_SSH_KEY` (dedicated SSH key), `BACKEND_PATH` (absolute, letters/digits/slashes, underscore or hyphen), `BACKEND_KNOWN_HOSTS` (verified OpenSSH host entry obtained independently). Use standard SSH port. Also set the four server profile secrets for the isolated CI probe; never use Dart defines for provider keys.
- Push to main: preflight lists missing names; otherwise build, test and stream the commit-tagged Docker image over pinned SSH. The host replaces only a managed container. Expect a brief interruption. It restores the prior container on failed readiness, **not** database changes. Inspect `/healthz`, `/readyz` (database and Redis must be OK), logs and authenticated voice flow. If interrupted with `vigil-backend-previous` present, inspect both containers before restoring manually. Retain known-good image tags for rollback and monitor disk. Revert the release commit for a reviewed redeploy.
