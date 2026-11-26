# VIGIL Android App — "Full Everything" Design

Date: 2026-08-03
Status: Approved (scopes 1 + 2)

## 1. Goal

Turn the existing Flutter client (`Hackathon/vigil-app`) into a **complete Android app** that:

1. **Backs every screen with the real FastAPI backend** (auth, messages, groups, rules,
   dashboard, sources, targets, webhooks, tts) plus a live WebSocket feed — not mock data.
2. **Implements native Android capabilities** so the phone behaves like the
   `ui-templates/vigil-terminal-app.html`:
   - **Wake word + voice commands** ("hey Vigil … play my playlist", "reply to @priya",
     "Vigil, pause alerts", "reduce volume").
   - **Music playback via voice** on the device.
   - **Barge-in**: when the assistant speaks TTS, **lower the media volume** (auto-duck),
     then restore it.
   - **Reply to WhatsApp/Telegram from a notification** via `RemoteInput` on the
     locked screen.
   - **TTS** the high-priority feed.
- Is delivered as a buildable **release APK** (`app-release.apk`).

## 2. Provenance / Reference Truth

- **UI reference:** `C:\Users\HP\Documents\OPENCODE\VIGIL\ui-templates\vigil-terminal-app.html` — defines connectors, alerts, messages, voice commands, stats cards, live feed.
- **Backend truth:** `Hackathon/backend/main.py` + `backend/routers/*`. Endpoints already exist; the app simply does not call most of them today.
- **Current app:** `Hackathon/vigil-app` — Flutter 3.24.3, theme tokens exact, 28/28 tests, screens wired into shell nav (commit `23f775a`).

### Backend ↔ app feature map (verified)
| HTML/UI feature | Backend endpoint | App today |
|---|---|---|
| Login (email/github/google/wallet) | `/api/auth/*` | stub "FREE ACCESS" only |
| Connectors | `/api/sources/*` (telegram/discord/jina/whatsapp), `/api/webhooks`, `/api/vault` | 9 hardcoded mock cards |
| Alerts | `/api/alerts` CRUD | 2 mock, in-memory |
| Messages (score/badge/filter) | `/api/messages`, `/api/messages/search` | mock |
| Chat send | `/api/chat`, `/api/chat/search` | mock |
| Groups + rules | `/api/groups`, `/api/rules`, `/api/groups/priority` | not wired |
| Dashboard stats + feed | `/api/dashboard/stats` + WebSocket `/ws` | static mock |
| TTS + voices + priority | `/api/tts*` | stub |
| Expected / targets | `/api/expected-messages`, `/api/targets` | not wired |
| Webhooks / config | `/api/webhooks`, `/api/config`, `/api/vault` | not wired |

## 3. Architecture

- **Client:** `vigil-app` (Flutter). **Server:** existing FastAPI backend, reachable at a
  **configurable base URL** (persisted via `shared_preferences`; default `http://localhost:8002`
  for dev; user can point it at LAN IP / public URL in Settings).
- **Auth:** real JWT (register / login / google / github / wallet). Token cached and attached
  as `Authorization: Bearer <token>` on every live request. 401 → clear token, back to login.
  "FREE ACCESS" stays as an **offline/demo** bypass (mock mode only).
- **Live data**: extended `LiveApiClient` calls all real endpoints with bearer auth. A
  WebSocket client subscribes to `/ws` for the ticking live feed (messages, alerts, stats).
- **Native bridge**: `MethodChannel`s in Dart dispatch to **real Kotlin** handlers in
  `android/app/src/main/kotlin/.../VigilPlugin.kt`.

### 3.1 Offline / degraded path
If `/api/health` probe fails (2s timeout) or no token, the app uses `MockApiClient()`
(unchanged behavior). Live mode requires reachable backend + auth. This keeps all 28 tests
green with the existing mock suite.

## 4. Components

| Component | File | Responsibility |
|---|---|---|
| `SettingsStore` | `lib/state/settings_store.dart` | persist base URL + mode (shared_preferences) |
| `AuthService` | `lib/services/auth_service.dart` | JWT register/login/google/github/wallet, token cache |
| `LiveApiClient` (extended) | `lib/api/live_api_client.dart` | all real endpoints + bearer rest + feed |
| `FeedClient` | `lib/services/feed_client.dart` | WebSocket `/ws` connect + reconnect with backoff |
| `TtsService` (real) | `lib/services/tts_service.dart` | `flutter_tts` wiring |
| `WakeWordService` (real) | `lib/services/wake_word_service.dart` | device `SpeechRecognizer` via MethodChannel |
| `VoiceCommandService` (real) | `lib/services/voice_command_service.dart` | map spoken intents → actions (play music, reply, pause alerts, volume down) |
| `BargeInService` (real) | `lib/services/barge_in_service.dart` | when TTS starts → AudioManager duck/volume-down media; restore on stop |
| `NotificationService` | `lib/services/notification_service.dart` | `flutter_local_notifications` + `RemoteInput` reply + action buttons |
| `ReplyViaNotification` | `lib/services/reply_service.dart` | bridge notification reply → chat send (new Message) |
| `MediaControllerService` | `lib/services/assistant_services.dart` (extend) | play/pause/skip the active media session |
| `AppLauncherService` | extend `assistant_services.dart` | launch music app (e.g. default player) |
| `AndroidBridge` | `android/.../VigilPlugin.kt` | Ktor MethodChannel handlers for wake/mic/duck/media volumes |
| Screens | existing `lib/screens/*` | wired to real `AppState` data (live source) |

## 5. Data Flow

1. `main()` → `SettingsStore.load()` → resolve base URL.
2. Build `LiveApiClient(url)`; probe `/api/health` (2s).
3. If live: `AuthService.restore()` → if token, validate; else back to login.
4. `AppState.init(live)` pulls real data (messages, alerts, connectors/sources, dashboard
   stats, groups, rules) and opens `FeedClient` on `/ws`.
5. Live feed messages → `AppState` → screens rebuild (scoreboard tick).
6. Voice: wake word recognized → `VoiceCommandService` parses intent → dispatch
   (play music / lower volume / reply / pause alerts).
7. Notifications: alert with type Speech/Push/Both → `NotificationService.show` with
   `RemoteInput` reply action → reply executes → new message posted. WhatsApp/Telegram
   delivery delegated through the app's `sendReply` native bridge.

## 6. Android Native Capabilities (the "full capabilities")

The complete 12-capability set, mapped to the Dart service that owns it and how it works on Android.

### 6.1 Capability inventory

| # | Capability | Dart service | How it works on Android |
|---|---|---|---|
| 1 | Wake word listener | `wake_word_service.dart` | Continuous `SpeechRecognizer` listening for the trigger phrase on channel `com.vigil/wake_word`; arms the assistant. |
| 2 | Voice commands | `voice_command_service.dart` | After wake, next utterance is captured and parsed into an intent (check / reply / play / pause / volume / battery / open / copy / paste / dismiss). |
| 3 | TTS (speak) | `tts_service.dart` | flutter_tts reads high-priority feed and confirms actions aloud; also usable via backend `/api/tts`. |
| 4 | Barge-in / volume duck | `barge_in_service.dart` | On TTS start, request audio focus and `AudioManager.adjustStreamVolume(DOWN)` on media stream; auto-restore original volume on stop. |
| 5 | Notification speak | `notification_speak_service.dart` | High-priority incoming messages are spoken aloud immediately on arrival. |
| 6 | Locked-screen replies | `reply_service.dart` | Notification `RemoteInput` reply action → headless reply → new `Message` posted; if a WhatsApp/Telegram token is connected, delivered via backend send bridge. |
| 7 | Media control | `assistant_services.dart` → `MediaControllerService` | Play / pause / skip / rewind the active media session via `MediaControllerCompat`. |
| 8 | Play music by voice | `MediaControllerService` + `AppLauncherService` | Opens the default music app and starts playback (launcher intent + media session play). |
| 9 | App launcher | `assistant_services.dart` → `AppLauncherService` | Opens any installed app by package/name. |
| 10 | Accessibility actions | `assistant_services.dart` → `AccessibilityBridgeService` | Performs system actions (open shade/settings, toggle screen) via Accessibility service. |
| 11 | Device status | `assistant_services.dart` → `DeviceStatusService` | Reads battery, storage, Bluetooth, etc. and reports. |
| 12 | Clipboard | `assistant_services.dart` → `ClipboardService` | Read/write the system clipboard to seed other automation. |

### 6.2 Voice-command → capability matrix

| Spoken command (after "Hey Vigil") | Capabilities used | Result |
|---|---|---|
| "what's urgent?" / "check the sales group" | 2, 3, 4, 11 (feeds) | Pulls `/api/messages`, ducks music, speaks top-scored messages aloud. |
| "reply to @priya <text>" | 2, 6, 3, 4 | Sends a reply via the chat bridge, confirms by voice. |
| "reply later" / "dismiss" | 2, 6 | Drops or snoozes the pending notification. |
| "play [playlist]" / "play lofi" | 2, 8, 9 | Opens music app and starts playback. |
| "pause" / "next" / "skip" / "rewind" | 2, 7 | Drives the active media session. |
| "reduce volume" / "turn it down" | 2, 4 | Ducks media volume (persistent lower). |
| "open WhatsApp" / "open Maps" | 2, 9 | Launches the app hands-free. |
| "what's my battery" / "how much storage" | 2, 11, 3 | Speaks device status. |
| "copy the last message" / "paste <text>" | 2, 12 | Clipboard read/write. |
| "open notifications" / "turn off screen" | 2, 10 | Accessibility-driven system actions. |
| "pause alerts" / "resume" | 2 (state) | Toggles alert delivery in `AppState`. |

Every command that speaks also ducks music (4) and confirms via TTS (3). All 12 capabilities degrade to graceful no-ops when the platform is not Android (keeps Chrome/mock and tests green).

## 7. Settings screen additions
- Base server URL field (persisted).
- Mode indicator: live vs mock.
- Toggle for wake word, TTS alerts, notification alerts, barge-in/ducking.

## 8. Deliverable
`flutter build apk --release` → `build/app/outputs/flutter-apk/app-release.apk`.
Requires a JDK (Temurin 17) + `JAVA_HOME` set + Android SDK (present). A `--debug`
build can be used as a faster pre-flight if the release signing config is not yet set up.

## 9. Out of Scope (documented next phase)
- Full iOS/flutter desktop parity. Chrome target = mock/demo only.
- Real production TLS/OAuth flows on arbitrary cloud domains (uses backend's existing auth).
- Bundling the backend server binary in the APK (app is a thin client; backend is external).

## 10. Non-goals / constraints
- New app only at `Hackathon/vigil-app`. Backend files are read-only; no changes there.
- Keep existing 28 Flutter tests passing; add new tests for AuthService/SettingsStore/live client.
- Do NOT fix legacy/analyzer noise in Task 3 mock files.