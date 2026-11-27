# Vigil — Build Status (2026-11-27)

## Test matrix (all green)

| Suite | Result |
| --- | --- |
| Flutter unit + offline UI | 94 passed, 6 skipped, 0 failed |
| Flutter live client E2E (real backend) | 3/3 passed |
| Flutter live UI E2E (real backend, real HTTP) | 3/3 passed |
| Backend unit suite (pytest) | 169 passed, 15 skipped |
| Backend live API suite (httpx against running API) | 15/15 passed |
| `flutter analyze` | 33 info, 0 errors |
| Telegram multi-worker conflict | 0 conflicts after Redis poller lock (2 workers) |
| k6 capacity (50 VUs, limiter relaxed) | 143 req/s, p95 503 ms, 0 errors |
| k6 capacity (200 VUs) | saturated: 53 req/s, 3.35% timeouts -> scale horizontally |
| Docker image build (`export/Dockerfile`) | built OK (935 MB) - fixed: deps live in `backend/requirements.txt`, `tests/` is excluded by the root `.dockerignore` |
| Compose stack (postgres 17 + redis 8 + api) | all 3 containers healthy; /api/health, /readyz, /metrics all 200 |
| Seed + auth through the container | seed OK, login OK, authenticated `/api/messages` + `/api/dashboard/stats` return seeded data |

## Runtime state on the VM (`instabox exec test`)

- Backend: `http://127.0.0.1:8010` (uvicorn, 2 workers), Postgres 17 (`app` schema + canonical `public` schema), Redis 8.
- Public tunnel for phone testing: `https://chairman-union-dimension-combination.trycloudflare.com` (ephemeral quick tunnel, restarts with a new hostname).
- Demo login: `demo@vigilapp.io` / `VigilDemo!2026`.
- Export bundle: `/data/home/vigil-export-20261127-0944.tar.gz` (11 MB) + git history in
  `projects/vigil-android` (4 commits).

## Artifacts

- `vigil-app/build/...` removed to free space; release APK preserved at
  `dist/vigil-app-release.apk` (18 MB, sha256 `1e3ff44e...`).
- Export package: `export/` (Dockerfile, compose, k8s, k6, .env.example, Makefile, README).
- Load test: `export/loadtest/k6-api.js` (`VIGIL_SMOKE=1`, `VIGIL_VUS`, `VIGIL_NOSLEEP` knobs).
- QA checklist: `docs/QA-CHECKLIST.md`.

## Export validation (done)

`docker build -f export/Dockerfile .` -> image; `docker compose up -d` -> healthy stack;
seed + login + authenticated reads verified inside the containers. Two defects were found and
fixed during this validation: the Dockerfile referenced a non-existent root `requirements.txt`
(the manifest is `backend/requirements.txt`) and copied `tests/`, which the root `.dockerignore`
excludes.

## Known limitations

- Release APK is debug-signed (no release keystore yet) -> not Play-Store publishable.
- Emulator attempt stopped: no `/dev/kvm` (software emulation only) and the API 36 image
  demands a fixed 6 GiB data partition (7.2 GiB total) while the VM has ~5 GiB free.
  Emulator tooling kept at `/data/home/android-sdk/emulator`; re-add a system image when
  more disk is available.
- Rate limiting is per client IP (120/min default) -> shared carrier NATs can hit it.
- Telegram polling uses a Redis lock per bot token; a dedicated worker deployment is the
  alternative for higher fan-out.
- The quick tunnel is account-less and ephemeral (new hostname on restart).
