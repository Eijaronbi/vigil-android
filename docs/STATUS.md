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


## Command centre, agent servers and truthful permissions — 2026-12-03

### Command centre (app)
`lib/services/command_centre.dart` routes a spoken command to exactly one of
four routes: device, music, agent, vigil. Music is a separate route so media
requests never fall into the generic device path. The LLM path
(`POST /api/voice/interpret`) only runs when no local rule matched, and it
returns a canonical intent the app replays through the same executor.

### Bring-your-own agent servers
Vigil does not host coding agents. The user connects a server they run:

| Adapter | What it talks to | Sessions |
|---|---|---|
| `agent_opencode` | `opencode serve` HTTP API | The server's own list |
| `agent_acp` | Agent Client Protocol (Claude Code, Codex, ...) | Started through Vigil |
| `agent_openai` | Any `/chat/completions` gateway | History mirrored by Vigil |

Backend: `backend/routers/agents.py` (list, connect, sessions, prompt, ask) and
`backend/integrations/connectors/agent_servers.py` (the three adapters).
Voice: "ask claude to fix the failing test" posts that prompt to the connected
server and returns the answer summarised for speech.
Tests: `tests/test_agents_voice.py` drives the whole path against a fake
opencode server (10 tests).

### Permissions are read, not claimed
`lib/services/permission_state_service.dart` checks each permission group
through the native plugin (`check_setting`) and the onboarding screen reflects
the real OS state, flipping to granted on resume. Nine groups are covered:
microphone, notifications, notification access, accessibility, overlay,
contacts, phone state, place calls, camera.

### Native capability layer
`VigilDeviceCapabilities.kt` (torch, volume get/set/adjust, media keys, seek and
position through the active MediaSession, app labels and launch by label,
contacts, calls, caller id), `VigilAccessibilityService.kt` (read-only tree
snapshot, actions only inside an agent session), `VigilNotificationListenerService.kt`,
`VigilForegroundService.kt`, `VigilCallStateReceiver.kt`, `VigilPermissions.kt`.

### App shell
Bottom navigation with six equal columns (Home, Links, Alerts, Chat, Voice,
Settings). The old two-row top navigation is gone.

## Clerk login, WhatsApp on Baileys, voice tools — 2026-12-06

### Clerk is the only door
`POST /api/auth/clerk` verifies the Clerk session token against the instance
JWKS, reads the profile from the Clerk Backend API (email included, the session
token has none), and maps it to a Vigil account by `clerk_user_id`. A legacy
account is claimed once and loses every other login. Two Clerk users can never
share an account or reach each other's data.

Phone side: `clerk_auth` (pure Dart), `ClerkService` (email + password, email
code, Google, GitHub), a Clerk-only login screen (FREE ACCESS and the fake
social buttons are gone), and a `vigil://clerk-callback` deep link handled by
`VigilDeepLinkPlugin.kt`.

### WhatsApp in the cloud (Baileys)
`wa-bridge/src/server.js` is the WhatsApp sidecar: one session per user,
stored like WhatsApp Web. Login works by QR code (data URL) or by an 8-character
pairing code, both verified live on the VM. Messages are read and sent through
the same session, inbound messages are forwarded to the backend webhook, and
sends are paced like a human (typing presence plus a delay).

| Endpoint | Purpose |
|---|---|
| `POST /connect` | start or resume a session, returns the QR and pairing code |
| `GET /qr` | fresh QR for the phone |
| `POST /webhook` | where inbound messages are posted |
| `POST /send` | send a message, paced like a human |
| `POST /chats` | recent chats with unread counts |
| `POST /messages` | messages of one chat or the whole session |
| `POST /read` | mark a chat read |
| `POST /resolve` | name to chat id |
| `POST /disconnect` | log out |

The app links the account from Connectors: the WhatsApp wizard shows the QR and
the pairing code and polls until the phone is linked.

### Every connector, drivable by voice
`backend/routers/connectors.py` gives one API for every messaging app:
`/api/connectors`, `/api/connectors/{source}/chats`, `/messages`, `/send`,
`/read`, `/resolve`. The voice agent plans `list_chats`, `read_chats` and
`send_chat` steps; the phone runs them through `ConnectorService`, and a send
always asks for confirmation first ("Send 'on my way' to David Paul on
WhatsApp?").

### Cloud tools the agent can always use
`backend/voice_tools.py` runs in the backend, so the phone never sees these
steps: `web_search` (Bing, DuckDuckGo, Jina, Serper), `web_fetch` (read one
page), `ask_agent` (Claude, Claude Code, Codex, ChatGPT, opencode through the
agent servers the user brought) and `run_workflow` (n8n). The plan is executed
once, the result goes back to the model, and the answer comes back as one
spoken sentence.

### Never "I do not know that command"
An answer from the model is spoken even when the confidence is low. When the
router cannot place the utterance, the agent planner gets it anyway and asks
exactly one clarifying question.

### Listening with the screen off
The microphone now belongs to `VigilForegroundService`, not to the activity:
the recogniser keeps running when the phone is locked, a partial wake lock
keeps the CPU awake, and the service pushes transcripts to Dart through
`VigilForegroundService.listener`.

### The version that killed the QR
The bridge reads the WhatsApp Web protocol version live from
`web.whatsapp.com/sw.js`. Baileys' own version lookup now answers 404 and
falls back to a stale version, and WhatsApp rejects that with
`405 Method Not Allowed` during registration. The symptom was a dead QR and a
session that stayed in `closed`. Both the phone bridge and the VM bridge
produce a QR again (9.1 kB data URL) and a pairing code (`8AR9A6M6`).

### The phone-local database drifted
`backend/database.py` migrated the schema with Postgres-only
`ALTER TABLE ... ADD COLUMN IF NOT EXISTS`, and swallowed the error, so the
phone-local SQLite database never got the new columns and the API refused to
boot with `no such column: users.clerk_user_id`. The migration now uses the
right dialect per database and logs a failure instead of hiding it.

### Test matrix (2026-12-06)

| Suite | Result |
| --- | --- |
| Flutter unit + offline UI | 153 passed, 6 skipped, 0 failed |
| Backend unit suite (pytest) | 215 passed, 15 skipped |
| `flutter analyze` | 34 info, 0 errors |
| Baileys sidecar on the VM | QR and pairing code verified live, send/chats/messages paths exercised |
