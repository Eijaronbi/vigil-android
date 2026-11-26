# Vigil — Never Miss What Matters

Multi-platform message monitor with AI classification, voice alerts, and on-chain Memory Vault on Monad.

## Current Status

**Live-ready MVP.** Backend on FastAPI, 149 passing backend tests + 179 passing Flutter tests. All connector state is truthful — no mock data. See `progress.md` and `findings.md` for the full audit.

### ✅ Completed

- **Telegram watcher** — Bot `@Vigil_watch_bot` polling, auto-reply for HIGH messages, connected status is real (from `.env` token)
- **Jina Reader watcher** — Twitter/X + Facebook public profile polling via `r.jina.ai`
- **Discord watcher** — Real bot token connect, 20s ready timeout, true username in `/api/sources`
- **Gmail watcher** — IMAP/OAuth, no-celery fallback (60s poll) + auto-creates inbox group
- **WhatsApp (path 1)** — Chrome extension (MV3): monitors web.whatsapp.com, POSTs to backend, auto-types the AI reply into the compose box
- **WhatsApp (path 3)** — Android notification-read: `VigilNotificationListenerService` bridges WhatsApp/Telegram/Gmail notifications to TTS + reply
- **AI classification** — Keyword rules + LLM urgency scoring (OpenRouter/Groq)
- **TTS — Kokoro-82M local** — `kokoro-onnx` runs offline on the server (`af_heart` default, 100+ voices, WAV output, auto 503 with graceful fallback). Download models once via `python -m backend.scripts.fetch_kokoro_models`
- **Truthful `/api/sources`** — Each connector reports real `connected`, `connected_via`, and last-seen heartbeat
- **Chat API** — `POST /api/chat/query`, `POST /api/chat/reply`, `GET /api/chat/summary` (auth-optional for the companion app)
- **Flutter app (`vigil-app`)** — Terminal-style 6-tab UI, live connectors screen (all 9 with real connect wizard), wake-word voice, notification speak, web feed
- **WebSocket** — Real-time message push
- **Chrome extension** — Config popup with backend URL + auth token (no rebuild needed)

### 🔴 Not Done / Needs Work

| Issue | Details |
|-------|---------|
| **WhatsApp Cloud API** | Needs a Meta-verified business number; `WHATSAPP_*` env vars are read but untested live |
| **Mainnet deploy** | Memory Vault contract only on testnet. Needs real MON in deployer wallet. `python contracts/scripts/deploy.py mainnet` |
| **Gmail OAuth** | Needs a real Google Cloud project + refresh token |
| **Release APK** | Built 2026-10-28: `vigil-app/build/app/outputs/flutter-apk/app-release.apk` (83.5 MB, SHA256 `06F18068...9704`). Release-signed (CN=VIGIL). Not installed; needs a physical Android 11+ device. |

## VPS Deploy (backend)

The backend is a single FastAPI app. Two options:

### Option A — Fly.io (easiest)

```bash
fly launch
cp .env.example .env   # fill in real values
fly secrets set --from-file .env
fly deploy
```

`fly.toml` and `Dockerfile` are already in the repo (`internal_port 8080`, auto TLS).

### Option B — Bare VPS (systemd + Caddy)

```bash
# on the VPS
git clone <your-repo-url> /opt/vigil
cd /opt/vigil
python3 -m venv .venv && .venv/bin/pip install -r backend/requirements.txt
cp .env.example .env && nano .env    # fill in real values

# systemd unit: /etc/systemd/system/vigil.service
[Unit]
Description=Vigil backend
After=network.target
[Service]
WorkingDirectory=/opt/vigil
ExecStart=/opt/vigil/.venv/bin/uvicorn backend.main:app --host 127.0.0.1 --port 8002
Restart=always
EnvironmentFile=/opt/vigil/.env
[Install]
WantedBy=multi-user.target
```

```bash
systemctl enable --now vigil

# Caddy reverse proxy (automatic HTTPS): /etc/caddy/Caddyfile
vigil.yourdomain.com {
    reverse_proxy 127.0.0.1:8002
}
```

### Point the clients at your VPS

| Client | Where |
|--------|-------|
| **Flutter app** | Settings → Server URL → `https://vigil.yourdomain.com` |
| **Chrome extension** | Popup → Backend URL + auth token |
| **WebSocket feed** | Same origin, `/ws` (Caddy proxies it automatically) |
| **Gmail OAuth** | Gmail uses a **refresh token** (no redirect URI / callback route). Create an OAuth client, then put `GMAIL_OAUTH_CLIENT_ID`, `GMAIL_OAUTH_CLIENT_SECRET` and `GMAIL_OAUTH_REFRESH_TOKEN` in `.env` |

> Telegram uses **polling** (no webhook), so no public URL is needed for the bot. WhatsApp Cloud API webhooks should point at `https://vigil.yourdomain.com/api/sources/whatsapp/webhook`.

## Quick Start (Local)

```bash
pip install -r backend/requirements.txt
python -m backend.main
# Open http://localhost:8002
# Login with AUTH_PASSWORD or connect MetaMask
```

Run tests:

```bash
cd backend && python -m pytest -q     # 149 tests
cd vigil-app && flutter test          # 179 tests
```

Release signing reads `VIGIL_KEYSTORE_PATH`, `VIGIL_KEY_ALIAS`,
`VIGIL_KEYSTORE_PASSWORD`, and `VIGIL_KEY_PASSWORD` from the environment.
Without them Gradle warns and falls back to the debug key. The keystore and
credentials are local-only (`.env` + `vigil-app/android/keystore/`, gitignored);
back them up before distributing updates.

## Architecture

```
MetaMask Wallet ──signs auth──> Backend ──session token──> Frontend
                                                                    │
Messages (TG/Gmail/Discord/Twitter/FB/WhatsApp) ──> AI Classifier ──> SQLite
                                                                    │
                                    ┌─ Important? ──> TTS Voice Alert + WebSocket
                                    │
                                    └─ Commit Batch ──> MemoryVault Contract (Monad)
```

## Memory Vault (Monad Testnet)

- **Contract**: `0x819b869951dEa78C2BeEf5dD79691CbbB861bfFc`
- **Explorer**: https://testnet.monadexplorer.com/address/0x819b869951dEa78C2BeEf5dD79691CbbB861bfFc
- **Chain**: Monad Testnet (ID: 10143)
- **How it works**: Important messages → SHA-256 Merkle tree → root hash committed to contract. Messages stay off-chain, anyone can verify inclusion with proof.

## Project Structure

```
hackathon/
├── index.html              # Dashboard UI
├── backend/
│   ├── main.py             # FastAPI app
│   ├── config.py           # Settings from .env
│   ├── routers/
│   │   ├── auth.py         # Wallet + password auth
│   │   ├── sources.py      # Truthful source connections
│   │   ├── chat.py         # /query /reply /summary
│   │   └── ...
│   └── watchers/
│       ├── telegram_watcher.py
│       ├── discord_watcher.py
│       └── jina_watcher.py   # Twitter/X + Facebook
├── extension/              # Chrome extension (WhatsApp web path)
├── vigil-app/              # Flutter app (Android + web companion)
├── contracts/              # MemoryVault.sol + deploy scripts
└── android-app/            # Legacy Flutter prototype (superseded by vigil-app)
```
