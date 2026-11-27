# Vigil Backend + Android App — Export Package

Production-grade backend for the Vigil Android app: multi-tenant schema, Redis-backed
rate limiting, Prometheus metrics, hardened HTTP middleware, and a Flutter client that
works online and offline.

## Layout

```
backend/                 FastAPI application (legacy API layer -> Postgres schema `app`)
production/schema.sql    Canonical multi-tenant schema (46 tables, uuid PKs, RLS) in `public`
vigil-app/               Flutter Android client
tests/                   Backend unit suite + live API suite
export/                  This package: Docker, Kubernetes, load test, env template
```

## Quick start (Docker Compose)

```bash
cp export/.env.example export/.env      # then fill the secrets
export $(grep -v '^#' export/.env | xargs)
make up                                  # postgres + redis + api
make seed                                # demo data
curl -s localhost:8000/api/health | jq
```

Demo login after seeding: `demo@vigilapp.io` / `VigilDemo!2026`.

## Kubernetes

```bash
kubectl apply -f export/k8s/namespace-config.yaml
kubectl apply -f export/k8s/datastores.yaml
kubectl apply -f export/k8s/api.yaml
```

Edit `export/k8s/namespace-config.yaml` first: replace the `REPLACE_*` secrets, point the
image at your registry, and set the ingress host. The HPA scales 3 -> 30 pods on CPU/memory;
the PDB keeps two pods available during node drains.

## Capacity model (100k users)

| Layer | Sizing |
| --- | --- |
| API pods | 3 replicas, 250m-2 CPU / 512Mi-1Gi each, HPA to 30 |
| Postgres | 1 writer + read replicas; `app` schema holds hot tables, `public` holds tenant data |
| Redis | rate-limit counters, auth-failure backoff, bot-poller locks, WS fan-out |
| Mobile | app talks to the API over HTTPS; no long-lived DB connections |

Sizing rules used: ~2 RPS sustained per 1k daily-active users at 10 messages/user/hour,
peak factor 4x, API p95 budget 500 ms, DB budget 100 ms per query, Redis O(1) per request.
Measure with `make k6` (k6 script in `export/loadtest/k6-api.js`) before changing replicas.

### Measured (free-tier VM: 4 vCPU / 8 GB, 2 uvicorn workers, Postgres + Redis on the same box)

| Load | Result |
| --- | --- |
| 50 VUs, 1-3 s think time (~38 req/s) | p95 8.8 ms, 0 errors, 100% checks |
| 50 VUs, no think time (143 req/s) | p95 503 ms, 0 errors, 100% checks |
| 200 VUs, no think time | 53 req/s, 3.35% timeouts, p95 813 ms -> saturated |

Interpretation: one replica of this size sustains **~140 req/s at a 500 ms p95** and
saturates around 100-200 concurrent clients. With 20k daily-active clients polling every
30 s (~670 req/s) plus a 4x peak factor, plan for **6-10 replicas** at this size, or fewer
replicas with more CPU each. The included HPA (3 -> 30 pods on CPU/memory) covers that
range. Re-measure on the target infrastructure before committing to replica counts.

The rate limiter is per client IP (120 req/min default, 600/min ingest). The capacity runs
above used a relaxed-limit instance; with the production limits a single NAT'd IP saturates
its bucket, which is the intended behaviour but matters for carrier-grade NAT users.

## Security model

- JWT access tokens (HS256), hashed refresh-token storage, PBKDF2 password hashing.
- Rate limiting in Redis (`vigil:rl:*`); in-memory fallback when Redis is down.
- `BodySizeLimitMiddleware` (413), `TrustedHostMiddleware`, optional HTTPS redirect,
  HSTS + CSP in production, `X-Content-Type-Options`, `X-Frame-Options: DENY`,
  `Referrer-Policy`, `Permissions-Policy`.
- Startup fail-fast: `production_problems()` blocks boot on missing/weak JWT secret,
  unchanged `AUTH_PASSWORD`, missing Postgres URL, KEK, Redis URL, or CORS origins.
- Secrets are never logged; `.env` is git-ignored, `.env.example` is the template.
- Postgres RLS on 42 canonical tables; the legacy API schema is tenant-scoped by query.

## Testing

```bash
make test        # backend unit suite (163 passed / 15 skipped at time of writing)
make test-live   # live API suite; needs VIGIL_E2E_BASE_URL
make e2e         # Flutter suite (offline + unit)
```

Live Flutter suites (opt-in, need the backend running):

```bash
cd vigil-app
flutter test --dart-define=VIGIL_RUN_LIVE_TESTS=true \
             --dart-define=VIGIL_DEV_LOGIN=true \
             --dart-define=VIGIL_API_BASE_URL=http://127.0.0.1:8000 \
             test/live_backend_e2e_test.dart test/live_ui_e2e_test.dart
```

## Android build

```bash
cd vigil-app
flutter pub get
flutter build apk --release --dart-define=VIGIL_API_BASE_URL=https://api.vigilapp.io
```

The produced APK is signed with the debug key. For store distribution, create a release
keystore (`keytool -genkey -v -keystore upload.jks -keyalg RSA -keysize 2048 -validity 10000`)
and configure `android/key.properties` (git-ignored). The app needs minSdk 24 and NDK
28.2.x for the `jni` dependency pulled in by `shared_preferences_android` /
`path_provider_android`.

## Operations

- `GET /api/health` — liveness + component status
- `GET /readyz` — readiness (database, redis)
- `GET /metrics` — Prometheus exposition (`vigil_http_requests_total`, `vigil_build_info`)
- `make logs` / `docker compose logs -f api`

## Known trade-offs

- The Android client polls `/api/alerts` every 30 s by default and uses a WebSocket feed
  when available; the poll interval is configurable per client.
- Rate limiting is a fixed-window counter, not a sliding window: cheap and Redis-friendly,
  but a boundary burst can reach 2x the nominal limit.
- Telegram polling uses a Redis lock so only one worker calls `getUpdates`; a dedicated
  worker deployment is the alternative for higher fan-out.
- The canonical schema (`production/schema.sql`) is the target architecture; the `app`
  schema is the currently served API layer. Both live in the same database without
  collisions.
