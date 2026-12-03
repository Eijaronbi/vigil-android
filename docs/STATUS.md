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
| Release-signed APK | built + verified: V2 signer `CN=Vigil` (cert SHA-256 `b5c166e1…`), backend URL baked in, 50 MB universal (arm64/armeabi/x86_64), sha256 `cb3ec962…` |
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

## Operations notes (from the 2026-11-28 rebuild)

- The Gradle/Kotlin build originally **OOM-killed the whole VM** (Kotlin daemon reached
  2.2 GB RSS on an 8 GB box with ~2 GB free) and the sandbox went unreachable; the box
  was power-cycled and the backend/tunnel restored from disk.
- Fix: `vigil-app/android/gradle.properties` now pins `org.gradle.jvmargs=-Xmx1280m`,
  `kotlin.daemon.jvmargs=-Xmx900m`, `kotlin.compiler.execution.strategy=in-process`,
  `org.gradle.workers.max=2`. The release build then completed in 143 s with no OOM.
- `android/local.properties` must point at the real SDK (`sdk.dir=/opt/android-sdk`); a
  stray `/data/home/android-sdk` symlink made Gradle look for the NDK in the wrong root.
- `vigil-app/android/app/build.gradle` now reads `android/key.properties` and signs
  release builds with `upload.jks` when present, falling back to the debug key otherwise.
- A watchdog (`/data/home/vigil_watchdog.sh`) keeps the API and the Cloudflare tunnel
  alive; it restarts the API if `/api/health` fails and re-creates the tunnel if it dies.
- The quick tunnel hostname changes whenever the tunnel restarts, so the URL baked into
  the APK can go stale - the app's Settings screen can override it at runtime.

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

## On-device mode (phone-local backend) - 2026-12-03

The Instabox free tier auto-pauses the sandbox after ~30 min of low activity, and
the quick-tunnel hostname changes on every restart, so the phone no longer depends
on the VM:

- `vigil-app-local-arm64.apk` (18 MB, arm64 only): re-signed with the **Android
  Debug key** so it installs *over* the previously installed build (a release-signed
  APK cannot replace a debug-signed one - that is the "package conflicts with
  another app" error), and patched with `network_security_config.xml` so plain
  `http://` to 127.0.0.1 is allowed. Built with apktool + apksigner (the Flutter SDK
  was lost when the sandbox crashed during the earlier OOM, so no Dart rebuild).
- Backend runs on the phone itself: Termux + SQLite, started with
  `bash /storage/emulated/0/vigil/start-local-backend.sh` (port 8000), seeded with
  the demo tenant (`demo@vigilapp.io` / `VigilDemo!2026`). Verified from the phone:
  `/api/health` 200, login 200, `/api/messages` 200, `/api/dashboard/stats` 200.
- The app's baked-in URL (the old cloudflare tunnel) must be changed once in the app
  settings to `http://127.0.0.1:8000`; the runtime override lives in SharedPreferences
  (`vigil.base_url`).

### Secret hygiene
`/data/home/.env` and `production/.env` hold **real** production credentials
(Telegram bot token, Groq/OpenRouter/Jina/Supabase/Clerk/NVIDIA/Brevo keys, wallet
private key, JWT secret, keystore password). They are git-ignored and were removed
from the export tarball (`export/.env.example` is the template instead); the earlier
phone bundle that contained them was deleted. Git history contains no secrets.
