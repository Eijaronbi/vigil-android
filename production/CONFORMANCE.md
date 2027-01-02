# Vigil — PRD conformance matrix

## Release branch delta — 2027-01-02

Not production accepted. The historical matrix below is an implementation
inventory, **not** evidence of end-to-end acceptance.

- AUTH: compatibility email routes now use Argon2id, successful legacy login
  upgrades bcrypt, and shared free login is development-only. Production tenant
  mapping, rotation across the app, and live Clerk/Postgres isolation remain open.
- CON: per-sid lifecycle serialization in one bridge process; live QR, reconnect
  and cross-process ownership still need evidence. MSG/AS/AUD: recheck delivery,
  agent contracts and append-only audit against real infrastructure.
- VOICE/CAP: independent timeouts, concurrent passive capability checks; device
  QA still required. Verify accessibility configuration, screen-off voice,
  lock-screen replies, permission changes, battery and latency on Android.
- AGENT: bounded Dart plans, stale result rejection, no passive event cache and
  initial sensitive-tree checks. These are not comprehensive secure-screen or
  payment controls. Missing OPAY replay, confirmation ledger and audit export.
- RAMP and business metering/billing remain open. No financial release.

## Current acceptance matrix — PRD 1.1 (supersedes historical status)

| ID | State | Evidence and outstanding checks |
|---|---|---|
| FR-LLM-01 | Profile tested | `backend/config.py`, routers, classifier, `tests/test_llm_profile.py`. CI push 53252647969 returned a nonempty live completion. Check production latency and fallback with real account quotas. |
| FR-LLM-02 | Partial | `backend/assistant_policy.py` version 2027-01-02.1 shared by agent, intent and chat. Prompt coverage is not runtime authorization. Adversarial and live device cases remain. |
| FR-CON-VOICE | Partial | Named routing in `command_centre.dart`, connectors screen and `backend/voice_tools.py`; live auth, execution and revoke evidence required per connector. |
| FR-PERM | Implemented; device verification pending | `VigilPermissions.kt`, `MainActivity.kt`, `VigilPlaybackService.kt`, Music and onboarding. See `docs/ANDROID_CI.md` for API split, Settings destinations and test coverage. Verify manual toggles, revocation, actual audio and UI parity on hardware. |
| FR-UI-VOICE / FR-LOCK | Partial | Facebook navigation subset and `VigilOverlayService.kt`; verify actual UI, OPAY barriers, microphone, wake, overlay revocation and locked privacy on device. |
| FR-P2P | Blocked | Command centre declines unsupported transactions. Partner, confirmation ledger and settlement flow not accepted. |
| FR-PC | Partial | Attended RustDesk launch only; no demonstrated cross-country pairing, Excel, CSV or file operations. Reverse direction tracked outside this repo. |
| FR-CI | Partial | `build-apk.yml`, `backend.yml`, `tools/ci/`. Prior emulator failures require a clean matrix rerun. No signing or hardware acceptance inferred. |
| FR-HOST | Partial | Dockerfile, Compose, lock, setup and main deploy workflow. Local Uvicorn and CI Compose probes passed; SSH rollback simulated, no production deployment demonstrated. |

**Prompt audit.** The planner described phone actions, WhatsApp/Telegram and agent tools but did not define disconnected targets, overlay consent, locked privacy, P2P confirmation or PC boundaries. The intent system message specified JSON only; chat focused on monitoring and search and put retrieved context in a system message. The shared policy now distinguishes authorization from capability and requires fresh UI evidence. Retrieved chat context is no longer a system message. Agent summaries and auto-replies have scoped untrusted-input rules. Song matching and scoring remain narrow output contracts, not device executors.

## Historical baseline

Last updated: 2027-01-01 (UTC) · Build `91b1193e` (main)

Artifact: `vigil-apk-91b1193e54e32ccc02d461fec91fa5c385a23a98` — GitHub Actions run
`53090645828` (conclusion **success**). Delivered to device as `Vigil-debug.apk`
(170 MB universal debug APK, ABIs arm64-v8a + armeabi-v7a, 610 entries).

## Verification evidence for this build

| Check | Result |
|---|---|
| `flutter analyze` | 0 errors (43 info lints) |
| `flutter test` | 168 passed |
| backend `pytest` | 266 passed (excl. `tests/test_e2e_live.py`; per-file all pass) |
| AssemblyAI TTS `POST /api/voice/tts` | real WAV returned — PCM 16-bit mono 24 kHz, model `assemblyai-tts-1-1`, voice `aai-montgomery` |
| Signing | `upload.jks` + `key.properties` present and git-ignored (not tracked); release build gated on `KEYSTORE_BASE64` secret |

## Conformance by FR family (grounded in tree at `91b1193e`)

| Family (PRD §) | Status | Evidence |
|---|---|---|
| FR-AUTH — accounts, tenancy, devices (8.1) | **Implemented** | `backend/routers/auth.py`, `production_auth.py`, `backend/rls.py`, `backend/auth/pairing.py` (+ `tests/test_pairing.py`). Clerk RS256 session verify, tenant/role mapping, short-lived device pairing. |
| FR-CON — connectors & ingestion (8.2) | **Implemented** (FR-CON-11 live audit pending) | `backend/routers/{connectors,sources,integrations,webhooks}.py`, `backend/jina_service.py`, `backend/watchers/whatsapp_watcher.py`, `wa-bridge/` (Baileys sidecar). |
| FR-MSG — messages, classification, alerts (8.3) | **Implemented** | `backend/routers/{messages,alerts,rules,groups}.py`, `backend/tasks.py` (Celery), rules-first classification, quiet hours. |
| FR-VOICE — voice (8.4) | **Implemented** | `backend/routers/voice.py`, `backend/voice_agent.py`, `backend/voice_tools.py`, `backend/tts.py`; app `voice_service`, `cloud_voice_service`, `cloud_tts`, `tts_service`, `barge_in_service`, `wake_word_service`, `voice_command_service`, `command_centre`. Covers barge-in, re-arm regression, fuzzy contact resolution, command-centre routing, music mode, cloud ASR/TTS fallback (FR-VOICE-19). |
| FR-CAP — Android capabilities (8.5) | **Implemented**, device-level unverified | `device_capability_service`, `notification_service`, `notification_speak_service`, `reply_service`, `permission_*_service`; native `VigilAccessibilityService`, `VigilOverlayService`, `VigilForegroundService`, `VigilVoicePlugin`, `VigilMedia`. |
| FR-AS — bring-your-own agent servers (8.10) | **Implemented** | `backend/routers/agents.py`; app `agent_server_service`, `agent_loop_service`, `agent_turn`; opencode / ACP / OpenAI-compatible adapters. |
| FR-AUD — audit & Memory Vault (8.8) | **Implemented** (on-chain flagged) | `backend/routers/vault.py`, `backend/merkle.py`, `backend/onchain.py`, `backend/abi.py`. FR-AUD-03 Monad attestation behind a flag (P1). |
| FR-AGENT — closed-app agent, OPAY (8.6) | **Partial** | Agent loop + `agents.py` ship; OPAY deterministic skills (FR-AGENT-02) and recorded-tree replay not present. |
| FR-BIZ — dashboard & billing (8.9) | **Partial** | Dashboard screens ship (`backend/routers/dashboard.py`); usage metering, plans/entitlements, billing (FR-BIZ-03/04) not present. |
| FR-RAMP — crypto exchange / on-off-ramp (8.7) | **Not started** | No exchange adapter, delegated link, or order model in tree. Largest remaining P0 block. |

## Remaining P0 scope — implementation targets

1. **FR-RAMP** — provider-agnostic exchange adapter, delegated OAuth/PKCE link, voice
   order gates, no-custody schema, limits & idempotency (13 FRs).
2. **FR-AGENT-02/04/05/06/07** — OPAY deterministic skills, on-screen payment
   confirmation, PIN/biometric-screen blocking, step & wall-clock budgets, audited steps.
3. **FR-CAP device acceptance** — foreground 30-min screen-off, notification ≤2 s,
   locked-screen reply; needs a physical device or emulator (not available in CI).
4. **FR-CON-11** — live Baileys QR-link audit and one-session-per-user enforcement.

## Not claimed

- No real-device or emulator run in this environment; device-level acceptance
  (FR-CAP, FR-VOICE-17 screen-off) is unverified.
- No live Clerk / Supabase / WhatsApp round trip; tests use local stubs and
  ephemeral keys.
- No signed release APK produced; only the debug APK is built and delivered.