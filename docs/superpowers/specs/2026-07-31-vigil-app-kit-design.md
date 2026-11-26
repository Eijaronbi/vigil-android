# VIGIL Flutter App Kit — Design Document

## Overview

A new, runnable Flutter application built from the `vigil-terminal-app.html` prototype as the design reference. It replicates the terminal/CRT aesthetic and every screen of the HTML mock, but as a real cross-platform app (Android primary, desktop/web for preview). The app auto-detects the FastAPI backend and falls back to realistic mock data when the backend is unreachable, so it can be demoed with zero setup.

This is a **new app** (`Hackathon/vigil-app`) — the existing minimal Flutter app in `Hackathon/android-app` is left untouched.

## Design Reference

The HTML prototype (`VIGIL/ui-templates/vigil-terminal-app.html`) is the source of truth for screen layout, wording, and behavior. Theme tokens carry over:

| Token | Value |
|-------|-------|
| `--c-bg` | `#0A0A0A` |
| `--c-surface` | `#111111` |
| `--c-accent` | `#00FF41` |
| `--c-amber` | `#FFB000` |
| `--c-red` | `#FF4444` |
| `--c-border` | `#222222` |
| font | IBM Plex Mono |

## Platform Target

- **Android** — primary; all assistant services run here
- **Windows desktop / Chrome (web)** — preview targets on this machine via `flutter run -d windows` / `-d chrome`; assistant services degrade gracefully to no-ops
- Bundled font: IBM Plex Mono via `google_fonts` (offline fallback to `monospace`)

## Screens

Bottom navigation bar with a nested stack. Screens:

1. **Login** — `FREE ACCESS` banner + "enjoy it while it lasts 😉", provider row (Google / GitHub / Email me a link / Wallet) with brand logos, hint text. Any provider enters the app (free access).
2. **Connectors** — 9 vertical connector rows (Telegram, WhatsApp, Gmail, Instagram, Facebook, RSS, Discord, Slack, X/Web) with per-connector connect wizard. Wizard shows numbered steps + mode picker:
   - `token` / `api` / `oauth` / `url` → marks connector live
   - `public` (Jina page) / `watch` (group/channel/person) → creates an alert and routes to the Alerts tab
3. **Alerts** — the full alert management surface from the HTML:
   - New-alert inline form (platform, watch type, target, alert type, repeat 1–5 min)
   - Advanced setup: add links/groups/persons across platforms, "arm all as alerts"
   - Simulate selector (pick which armed alert) + alert-voice picker (30 voices / 5 regions)
   - Fire → repeat (1–5 min) → acknowledge loop with TTS, natural spoken wording from the HTML's `alertLine()` phrases
4. **Dashboard** — stat cards (status, messages/hr, high-importance, sources live `/9`), live feed with timestamps + badges, streaming updates, last command line, side sources panel.
5. **Voice & Wake Word** — wake-word presets (formal: VIGIL / Hey Vigil / Jarvis / Commander; funny: Dude / Computer / Boss / Morning Star) + custom field, STT engine picker, TTS voice picker (30 voices, 5 regions), test voice, voice commands list, transcript/reply panel.
6. **Messages** — inbox filtered by source and importance, mirroring the HTML feed.
7. **Settings** — server URL, auto-detect toggle, floating overlay, pause, TTS speed/pitch, wake word, theme accent.
8. **Phone Capabilities** — the Siri-like surface (see Assistant Services).

## Data Layer (Auto-Detect)

One `ApiClient` interface, two implementations:

- `LiveApiClient` — FastAPI endpoints:
  - `GET /api/health` (reachability probe)
  - auth: `POST /api/auth/login`-style provider endpoints
  - `GET/POST /api/targets`, `GET/POST /api/alerts`, `GET/POST /api/expected`
  - WebSocket `/ws` for streaming alerts
- `MockApiClient` — seeded realistic data (messages, alerts, connectors, feed) with simulated streaming every few seconds; immediate responses so every screen is demoable.

**Detection:** on launch, `GET /api/health` with a short timeout (≈2s). Reachable → live mode; failure/timeout → mock. A status banner on the Dashboard shows which mode is active with a retry control.

## Architecture

```
┌─────────────────────────────────────────────────────┐
│                 Flutter App (vigil-app)              │
│                                                     │
│  Screens (login/connectors/alerts/dashboard/        │
│   voice/messages/settings/capabilities)             │
│        │                                            │
│  AppState (ChangeNotifier) — single source of truth │
│        │                                            │
│  ApiClient interface                                │
│   ├── LiveApiClient  (FastAPI + WS)                 │
│   └── MockApiClient  (seeded data)                  │
│        │                                            │
│  Assistant services (Android, no-op elsewhere)      │
│   ├── NotificationSpeakService                      │
│   ├── MediaControllerService                        │
│   ├── AppLauncherService                            │
│   ├── AccessibilityBridgeService                    │
│   ├── DeviceStatusService                           │
│   ├── ClipboardService                              │
│   ├── VoiceCommandService (parser + routing)        │
│   ├── TTSService                                    │
│   └── WakeWordService                               │
└─────────────────────────────────────────────────────┘
```

- Single `AppState extends ChangeNotifier` holds connectors, alerts, messages, feed, settings — screens read from it and dispatch actions back through it.
- Service layer is injected via constructor (testable, swappable).
- Assistant commands flow: voice/text input → `VoiceCommandService` parses → dispatches to the matching service (media, launcher, clipboard, device status, screen reader, notification speak) or to `AppState` for app-local actions.

## Assistant Services (Siri-like, Android)

| Service | Capability | Android API |
|---------|-----------|-------------|
| `NotificationSpeakService` | Read notifications aloud with natural wording | `NotificationListenerService` + TTS |
| `ReplyViaNotificationService` | Reply to WhatsApp/Telegram/Slack DMs from the notification's Reply action — headless, works while the phone is locked, without opening the app | `NotificationListenerService` + `RemoteInput` / `PendingIntent.send()` |
| `MediaControllerService` | Control existing music apps (play/pause/next/volume), show now-playing | `MediaController` / `MediaSession` |
| `AppLauncherService` | "open WhatsApp", "open chat with @boss" | PackageManager + intents/deep links |
| `AccessibilityBridgeService` | Read on-screen text, expose auto-reply actions | `AccessibilityService` |
| `DeviceStatusService` | Battery, connectivity, device status readouts | BatteryManager, ConnectivityManager |
| `ClipboardService` | Copy/paste commands | ClipboardManager |
| `VoiceCommandService` | Parse commands, route to services; extend the existing parser | SpeechRecognizer + routing |
| `BargeInService` | Gate partial-results + energy-ratio + sustained window; interrupt TTS on user speech; echo cooldown | SpeechRecognizer + TTS output reference |
| `TTSService` | Speak alerts + replies; 30 voices / 5 regions | flutter_tts |
| `WakeWordService` | Preset + custom wake words (formal/funny), continuous listening | SpeechRecognizer |

All assistant services require user permission (runtime + settings-gated). On non-Android targets they are inactive no-ops with a "desktop preview" note.

## Speech Interruption (Barge-In) & Latency

Deliberately minimum-viable (no AEC library, no full-duplex audio engine). Follows the industry pattern summarized by Amazon's AVS `REPLACE_ALL` / `SpeechInterrupted` behavior; the one hard requirement — not self-triggering on the device's own TTS — is handled with an energy-vs-reference gate plus an echo cooldown, no acoustic echo cancellation dependency.

### TTS delays

- No queue or scheduling system. Each `speak()` cancels current speech and starts fresh (matches the existing `tts_service.dart` contract).
- Warm the TTS engine at app start (init language/voice) so the first alert avoids a cold-start gap. All other latency is natural engine latency, accepted as-is.
- If TTS is unavailable, fall back to a visual alert banner + feed entry (never silent).

### Barge-in flow (user interrupts while Vigil is speaking)

1. While Vigil speaks, the existing wake-word `SpeechRecognizer` listens at low latency for partial results. A `isSpeaking` flag gates this so barge-in only listens during active speech.
2. **Interrupt rule** — treat as a barge-in only when ALL hold:
   - a speech partial result is present, **and**
   - the mic input is significantly louder than the current TTS output reference (energy-ratio gate, `mic ≥ N × tts`), and
   - the speech persists ≥ ~200 ms (sustained speech window — rejects coughs, door slams, one-frame noise).
3. On interrupt → `tts.stop()` immediately, mid-sentence. **Do not resume or restart** the interrupted alert (Alexa's `REPLACE_ALL` contract).
4. Echo cooldown: after TTS stops, wait ~200 ms (reverb/AEC tail) before trusting mic input again; the wake word cannot re-barge for another ~1.5 s.

### After barge-in (what the user said)

The interrupted utterance is fed to `VoiceCommandService`:

1. **Matches a valid Vigil command** → execute it. This covers "Vigil is talking and the user interrupts to tell it to do something else."
2. **Does not parse as a command** → Vigil asks **once**: *"Did you need something?"*
   - If the user then gives a command → execute it.
   - If they say nothing / reply with another non-command → stay quiet (no nagging) until the next alert or wake word.

### Priority (matches AVS customer-first ordering)

Customer input (barge-in / commands) always preempts current TTS. Anything started as a barge-in command replaces the interrupted speech; the interrupted alert does not resume.

### Testing

- Unit tests: barge-in gate (`emitBargeIn` decision function — partial + ratio + sustained window), command-or-ask-once branching, no-resume behavior.
- Widget test: alert speaking → simulated partial results → TTS stopped → feed shows command executed or `did you need something?` asked once.

## Error Handling

- API failures → automatic mock fallback with a visible "offline / mock" banner; retry button.
- Assistant services missing permission → inline prompt that routes the user to system settings; never a hard crash.
- WebSocket disconnect → exponential backoff reconnect + status indicator.
- TTS unavailable → visual fallback (alert banner + feed entry) instead of silent failure.

## Permission Onboarding (first open)

After login, a mandatory **permission onboarding screen** requests every permission before the dashboard is shown:

| Permission | Type | Prompt method |
|------------|------|---------------|
| Microphone (`RECORD_AUDIO`) | Runtime | System dialog (batched on screen load) |
| Notifications (`POST_NOTIFICATIONS`) | Runtime | System dialog (batched on screen load) |
| Notification Access | Special | "Go to settings" → system screen → auto-detect on return |
| Display over other apps (overlay) | Special | "Go to settings" → system screen → auto-detect on return |
| Accessibility service | Special | "Go to settings" → system screen → auto-detect on return |

- Batchable runtime permissions fire immediately on screen load.
- Special permissions render as status rows (granted / pending) with a `[ go to settings ]` action per row; the app resumes and re-checks status when the user returns.
- Proceed to dashboard only when all are granted, or allow skip with a persistent warning banner that locked-screen replies, overlay alerts, and screen-reader actions are disabled.
- Media control, clipboard capture, and battery/connectivity reads require no permission.

## Testing

- Unit tests for `VoiceCommandService` command parsing/routing.
- Unit tests for `BargeInService` interrupt gate (partial + energy ratio + sustained window) and command-or-ask-once branching.
- Unit tests for `ApiClient` mock/live fallback logic.
- Unit tests for `ReplyViaNotificationService` reply-text injection (mock `PendingIntent`).
- Widget tests for the main screens (login → dashboard flow, alerts fire/acknowledge cycle) using the mock client.
- Run: `flutter test`.

## Deliverables

- Runnable Flutter app at `Hackathon/vigil-app`
- Preview on this machine: `flutter run -d windows` or `-d chrome` (mock mode by default)
- Backend mode: set server URL in Settings; app auto-detects live backend when running
