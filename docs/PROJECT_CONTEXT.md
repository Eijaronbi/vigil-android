# Vigil Android — Project Context, Verification & Gap Analysis

Authoritative context for anyone (human or agent) picking up this repository.
Read this before changing anything. It records what is **verified working**, what
is **partial**, and what is **not implemented**, with the evidence behind each.

Status vocabulary (from `vigil finish.txt` audit brief):
`PASS` verified working · `FAIL` tested and broken · `PARTIAL` partly works ·
`UNVERIFIED` could not be tested here · `NOT IMPLEMENTED` missing.

---

## 1. What this is

**Vigil** is a voice-first AI assistant for Android. The point of the product:
**use your voice to control anything that has an API endpoint** — the phone
itself, connected messaging apps, cloud services, and the coding agents you
already run.

Two halves live in this repo:

| Half | Path | Role |
|---|---|---|
| Flutter app | `vigil-app/` | The Android client: voice UI, overlay, accessibility agent, device capabilities, notification listener, media |
| FastAPI backend | `backend/` | Connectors, classification, alerts, voice routing, LLM interpretation, agent-server adapters, vault |

Supporting pieces: `wa-bridge/` (Baileys WhatsApp sidecar), `production/` (PRD +
specs), `tests/` (backend pytest), `vigil-app/test/` (Flutter tests),
`contracts/`, `docs/`, `designs/`.

---

## 2. How to build, test and run

### Flutter app
```bash
cd vigil-app
flutter pub get
flutter analyze --no-pub     # currently 0 errors, 43 info-level lints
flutter test                 # 168 tests, all passing
flutter build apk --debug    # installable, no signing secrets required
flutter build apk --release  # requires key.properties + upload.jks (see §6)
```
Toolchain used for development: Flutter **3.50.1** stable, JDK **17**,
Android SDK at `/opt/android-sdk`. CI pins the same (`​.github/workflows/build-apk.yml`).

### Backend
```bash
cd <repo root>
.venv/bin/python -m pytest tests/ -q --ignore=tests/test_e2e_live.py
```
**266 tests pass.** The full-suite run exceeds ~7 minutes and one live-network
test file hangs, so exclude `tests/test_e2e_live.py` (15 tests, skipped by
design — they need real credentials). Per-file runs all pass.

### APK via GitHub Actions
Push to `main`/`master` or run the **Build APK** workflow manually. It builds a
**debug APK always** (no secrets needed) and a **signed release APK only when
`KEYSTORE_BASE64` is configured**. Artifact: `vigil-apk-<sha>`.

---

## 3. Verified working (with evidence)

These were actually executed, not assumed.

| Area | Status | Evidence |
|---|---|---|
| Flutter test suite | **PASS** | `flutter test` → **168 passed**, 0 failures |
| Flutter static analysis | **PASS** | `flutter analyze` → **0 errors** (43 info lints) |
| Backend test suite | **PASS** | pytest → **266 passed** (e2e-live excluded) |
| AssemblyAI **TTS** endpoint | **PASS** | `POST /api/voice/tts` returns a real WAV: 76,844 bytes, `RIFF … PCM 16-bit mono 24000 Hz`, headers `x-tts-model: assemblyai-tts-1-1`, `x-tts-voice-id: aai-montgomery`. Verified against the live API with the configured key. |
| AssemblyAI **STT** endpoint | **PARTIAL/PASS** | `POST /api/voice/stt` wired (sync `universal-3-6-pro` + async `/v2` fallback). Code path verified; **not** exercised end-to-end from this environment (host blocked). |
| Always-on overlay | **PASS (code)** | `VigilOverlayService.kt` uses `TYPE_APPLICATION_OVERLAY`, declared in manifest, draggable pill, status line, 1x/2x/3x speed chips, auto-starts with the recogniser. **Not** run on a device here. |
| Continuous gesture swipe | **PASS (code)** | `VigilAccessibilityService` uses `dispatchGesture` (not coarse `ACTION_SCROLL_*`, which fails in feeds): `swipeStep`, `startContinuousSwipe` ("keep swiping down"), `stopContinuousSwipe`, `setSwipeMultiplier`. |
| Re-arm after a command | **PASS** | `_reopenMic()` no longer bails outside hands-free; auto-restart always on with `setRestartSuppression` echo-guard during TTS. 2 dedicated regression tests. |
| Fuzzy contact resolution | **PASS (code)** | `searchContacts` scores multi-token spoken names; `_routeCall` ranks and **asks once** when the top two are within 0.75 — fixes "call bro dayo". |
| LLM hybrid router | **PASS (code)** | Deterministic routers first, then LLM; `_replayText` now maps swipe/stop/speed/overlay families so the model's decision actually executes instead of dead-ending. |
| Agent-server adapters | **PASS** | `backend/integrations/connectors/agent_servers.py` ships **three** adapters on one contract: `agent_opencode`, `agent_acp`, `agent_openai`. Tests pass. |
| Memory Vault / audit | **PASS** | `backend/routers/vault.py`, `onchain.py`, `abi.py`; Merkle root attestation. Tests pass. |

---

## 4. PRD conformance matrix

`production/00-PRD.md` defines **96 functional requirements** across 10
sections. Summary by section:

| Section | FRs | Status | Notes |
|---|---|---|---|
| **FR-AUTH** accounts/tenancy/devices | 7 | **PASS** | Email/password, device pairing, token rotation, RLS, admin bootstrap. Tests: auth 13, pairing 9, clerk 11, user-isolation 13, admin-access 15. |
| **FR-CON** connectors/ingestion | 13 | **PARTIAL** | Telegram, Gmail, Discord, RSS, Twitter/Jina, WhatsApp watchers + `wa-bridge` Baileys sidecar exist and tests pass. **Baileys WhatsApp end-to-end not verified** (needs a linked device session). Generic HTTP/OpenAPI connector + webhooks present. |
| **FR-MSG** messages/classification/alerts | 10 | **PASS** | `classifier/rules.py` + `llm_scorer.py`, dedupe, thresholds, quiet hours, alerts router. Tests pass. |
| **FR-VOICE** voice | 20 | **PARTIAL** | Four-tier routing, barge-in, re-arm, overlay, swipes, command centre, music-by-name all implemented. **On-device behaviour (wake phrase, screen-off listening, first-utterance ≥95%) is UNVERIFIED** — needs a physical device. |
| **FR-CAP** Android capabilities | 8 | **PARTIAL** | `VigilDeviceCapabilities` + permission services implemented; notification listener + accessibility service registered. **Real-device permission/UI behaviour UNVERIFIED.** |
| **FR-AGENT** closed-app agent (OPAY) | 8 | **NOT IMPLEMENTED** | No OPAY skill code, no recorded-tree replay tests, no OCR/PIN-block detector found. The accessibility *plumbing* exists (`observe`, `openApp`, `tapText`, `typeText`, `scroll`, `sendMessage`) but the OPAY skill layer does not. |
| **FR-RAMP** crypto exchange / on-off ramp | 13 | **NOT IMPLEMENTED** | No exchange adapter, no `/ramp` router, no order/confirmation/allowlist model. This is the largest single gap. |
| **FR-AUD** audit & Memory Vault | 4 | **PASS** | Append-only audit, Merkle vault, Monad testnet attestation, hashes-only on chain. |
| **FR-BIZ** business dashboard/billing | 5 | **NOT IMPLEMENTED** | No Stripe/Paystack, no plans/entitlements, no usage metering. (P1/P2 scope.) |
| **FR-AS** bring-your-own agent servers | 8 | **PASS** | Three adapters (opencode / ACP / OpenAI-compatible), session listing, prompt posting, honest "no agent connected" reply. |

**Bottom line:** the voice/connector/agent-server/vault spine is real and tested.
The **money** features (FR-RAMP crypto, FR-AGENT OPAY skills, FR-BIZ billing) are
**not implemented** and are the bulk of remaining work.

---

## 5. Known gaps and open items

1. **FR-RAMP (crypto)** — entirely absent. Needs: provider-agnostic exchange
   adapter, OAuth2+PKCE delegated link, order model with confirmation rows,
   withdrawal allowlist + 24h delay, limits, idempotent submission, webhooks.
2. **FR-AGENT (OPAY)** — absent. Needs: deterministic skills (balance, airtime,
   data, bills, transfer draft), recorded-tree replay tests, LLM planner
   fallback, **PIN/password/biometric screen detector that blocks OCR and
   logging**, step/wall-clock budgets, kill switch, redacted audit.
3. **FR-BIZ** — absent (P1/P2).
4. **Device verification** — overlay drawing, accessibility actions, wake word,
   foreground-service survival with screen off, notification-listener latency,
   barge-in on real hardware: all **UNVERIFIED** here (no device/emulator).
5. **Baileys WhatsApp** — code present, **not verified** against a linked session.
6. **Lints** — 43 info-level `flutter analyze` issues (mostly
   `deprecated_member_use` for `package:flutter/material.dart` in tests).
   Non-blocking; CI marks the analyze step `continue-on-error`.
7. **Repo hygiene** — `production/downloads/*.apk`, `dist/*.apk`, `.venv`,
   `.tooling`, build dirs are gitignored/excluded. `upload.jks` and
   `key.properties` are **not tracked** (verified via `git ls-files`), so no
   signing key is in history.

---

## 6. Secrets required for a *signed* release build

The debug APK needs nothing. A signed release APK needs these GitHub
repository/environment secrets (the workflow writes `key.properties` +
`upload.jks` at build time; they are never committed):

| Secret | Meaning |
|---|---|
| `KEYSTORE_BASE64` | base64 of `upload.jks` |
| `STORE_PASSWORD` | keystore password |
| `KEY_ALIAS` | `vigil-release` |
| `KEY_PASSWORD` | key password |

`vigil-app/android/app/build.gradle` only applies the release signing config
**when `app/key.properties` exists**, so a missing keystore degrades to an
unsigned/debug build rather than failing configuration.

---

## 7. Where things live (quick map)

```
vigil-app/lib/
  services/command_centre.dart      voice routing + LLM intent replay
  services/device_capability_service.dart   MethodChannel('com.vigil/native')
  services/voice_service.dart       recognizer seam + restart suppression
  services/cloud_tts.dart           AssemblyAI cloud TTS (device fallback)
  services/tts_service.dart         cloud-first TTS orchestration
  services/barge_in_service.dart    RMS-ratio echo gate
  screens/voice_screen.dart         mic, engines, speak-and-reopen
  screens/shell_screen.dart         bottom nav
vigil-app/android/.../kotlin/com/vigil/vigil_app/
  VigilOverlayService.kt            always-on overlay pill
  VigilAccessibilityService.kt      screen read + gesture swipes + agent session
  VigilVoicePlugin.kt               method channel (TTS/STT/media/contacts/a11y)
  VigilDeviceCapabilities.kt        torch, volume, apps, fuzzy contacts
  VigilForegroundService.kt         recogniser + wake lock
  VigilMedia.kt                     local music library + playback
  VigilNotificationListenerService.kt
backend/routers/voice.py            /stt /tts /engines /turn /interpret
backend/voice_agent.py              AGENT_SYSTEM_PROMPT + step actions
backend/integrations/connectors/agent_servers.py   opencode/acp/openai adapters
production/00-PRD.md                the PRD (96 FRs)
```

---

## 8. Audit brief

The full QA mandate for this codebase is in
`/mnt/sdcard/airnomics/vigil finish.txt` (not part of the repo): a
comprehensive Flutter/Android audit — requirements conformance matrix,
codebase inspection, API/integration audit, functional + automated testing,
Android-specific audit, security audit, remediation, final verification and a
status-classified report. Key rules from it that were honoured here: **do not
fabricate test results**, **do not claim an integration works without
verifying it**, **do not delete functionality or comment out failing tests to
go green**, and **distinguish code-level verification from device testing**.
