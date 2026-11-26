# Vigil — Project Agent Instructions

## What this project is

Vigil is a multi-tenant, AI-powered message monitoring and auto-reply platform with:
- **FastAPI backend** (`backend/`) — auth, message ingestion, classification, TTS, WebSocket/SSE, per-user connectors.
- **Flutter/Android app** (`vigil-app/`) — voice commands, overlay, notification listener, live feed.
- **Chrome extension** (`extension/`) — WhatsApp Web message capture and compose-box reply.
- **Web dashboard** (`index.html`, `script.js`, `styles.css`) — browser-based UI.
- **Smart contracts** (`contracts/`) — Monad Memory Vault on-chain attestation.

## Run commands

```bash
# Backend (from repo root)
pip install -r backend/requirements.txt
uvicorn backend.main:app --reload --host 0.0.0.0 --port 8002

# Backend tests
python -m pytest -q                         # from Hackathon/

# Flutter app
flutter analyze                             # from vigil-app/
flutter test                               # from vigil-app/
flutter build apk --release --no-pub       # requires JAVA_HOME=C:\tools\jdk17\jdk-17

# Fetch Kokoro TTS models (one-time, requires Python < 3.14)
python -m backend.scripts.fetch_kokoro_models
```

## Architecture decisions — do not change without discussion

- **Per-user credentials**: every connector (Telegram bot token, WhatsApp Cloud API creds, Gmail OAuth) is stored in the `User` model in SQLite. Never use global env-var credentials when a user's own credentials exist.
- **No userbot/Telethon/Pyrogram**: Telegram must use the official Bot API only.
- **WhatsApp replies require Cloud API**: personal DM monitoring is read-only via Android NotificationListenerService.
- **On-device TTS is the Android fallback**: backend Kokoro TTS is optional and may be unavailable (Python 3.14 incompatibility).
- **Mock client is demo/test only**: `MockApiClient` must never be silently activated when the backend is reachable. The live client shows an "offline" state instead.

## Key bug surface areas

1. **Auth**: `POST /api/auth/admin-login` with `{"password": AUTH_PASSWORD}` is the fastest login path. The Flutter app stores the token in `SharedPreferences` via `SettingsStore.saveToken()`. Token is restored on startup via `AuthService.restoreToken()`.
2. **Message dedup**: `_save_and_broadcast` in `sources.py` deduplicates within a 30-second window by (group_id, source, sender, text). Do not remove this.
3. **Per-user alert dispatch**: `classification_service.py` reads `group.user.telegram_bot_token` and `group.user.telegram_chat_id`, NOT the global env vars.
4. **Per-user connector state**: `user_telegram_watchers`, `user_discord_watchers`, and `user_jina_profiles` in `sources.py` are the single source of truth for connector status per user. `list_sources` reads from these dicts.
5. **Voice reliability**: `CommandTranscriptGate` in Dart routes final transcripts immediately; stabilized partials (3x repeat) route with dedup cooldown. Kotlin `VigilVoicePlugin` emits `wake_result` events for both. Default wake word is `jerry`.

## Do not

- Change the `AGENTS.md` without reason.
- Add new Python dependencies without updating `backend/requirements.txt`.
- Add new Flutter dependencies without updating `vigil-app/pubspec.yaml`.
- Commit `.env` (only `.env.example`).
- Use `print()` in production backend code — use the `logging` module.
- Claim an integration works without a live test.
